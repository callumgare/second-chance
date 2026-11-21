/*
 * wine_host_wire.c -- see wine_host_wire.h.
 */
#include "wine_host_wire.h"

#include <bsm/libbsm.h>
#include <libproc.h>
#include <servers/bootstrap.h>
#include <string.h>

kern_return_t whw_check_in(const char *name, mach_port_t *service) {
    return bootstrap_check_in(bootstrap_port, name, service);
}

kern_return_t whw_look_up(const char *name, mach_port_t *port) {
    return bootstrap_look_up(bootstrap_port, name, port);
}

int whw_pid_path(pid_t pid, char *buffer, uint32_t size) {
    int length = proc_pidpath(pid, buffer, size);
    return length > 0 ? length : 0;
}

kern_return_t whw_port_set(mach_port_t *set) {
    return mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_PORT_SET, set);
}

kern_return_t whw_add_to_set(mach_port_t set, mach_port_t port) {
    return mach_port_move_member(mach_task_self(), port, set);
}

kern_return_t whw_connection_port(mach_port_t set, mach_port_t *port) {
    *port = MACH_PORT_NULL;
    kern_return_t kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, port);
    if (kr) return kr;
    if ((kr = mach_port_move_member(mach_task_self(), *port, set))) goto fail;
    // Sync 1: told once the send right hello_reply makes (and its copies) goes.
    mach_port_t previous = MACH_PORT_NULL;
    kr = mach_port_request_notification(mach_task_self(), *port, MACH_NOTIFY_NO_SENDERS, 1, *port,
                                        MACH_MSG_TYPE_MAKE_SEND_ONCE, &previous);
    if (kr) goto fail;
    return KERN_SUCCESS;
fail:
    whw_destroy_port(*port);
    *port = MACH_PORT_NULL;
    return kr;
}

kern_return_t whw_receive_port(mach_port_t *port) {
    return mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, port);
}

void whw_destroy_port(mach_port_t port) {
    if (port == MACH_PORT_NULL) return;
    mach_port_move_member(mach_task_self(), port, MACH_PORT_NULL);
    mach_port_mod_refs(mach_task_self(), port, MACH_PORT_RIGHT_RECEIVE, -1);
}

void whw_release_right(mach_port_t port) {
    if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
}

void whw_destroy_set(mach_port_t set) {
    if (set != MACH_PORT_NULL) mach_port_mod_refs(mach_task_self(), set, MACH_PORT_RIGHT_PORT_SET, -1);
}

kern_return_t whw_receive(mach_port_t port, void *buffer, size_t capacity, mach_msg_timeout_t timeout_ms, whw_message *out) {
    memset(out, 0, sizeof *out);
    if (capacity < sizeof(mach_msg_header_t) + sizeof(mach_msg_audit_trailer_t)) return KERN_INVALID_ARGUMENT;
    mach_msg_header_t *h = buffer;
    mach_msg_option_t options = MACH_RCV_MSG | MACH_RCV_TIMEOUT
        | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) | MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT);
    kern_return_t kr = mach_msg(h, options, 0, (mach_msg_size_t)capacity, port, timeout_ms, MACH_PORT_NULL);
    // Too big for any message of the protocol: without MACH_RCV_LARGE the
    // kernel has already taken it off the queue and destroyed it.
    if (kr == MACH_RCV_TOO_LARGE) return KERN_INVALID_ARGUMENT;
    if (kr) return kr;

    mach_msg_audit_trailer_t *trailer = (mach_msg_audit_trailer_t *)((char *)h + round_msg(h->msgh_size));
    out->pid = audit_token_to_pid(trailer->msgh_audit);
    out->euid = audit_token_to_euid(trailer->msgh_audit);
    out->local = h->msgh_local_port;
    out->msg_id = (uint32_t)h->msgh_id;

    char *p = (char *)(h + 1);
    char *end = (char *)h + h->msgh_size;
    if (h->msgh_bits & MACH_MSGH_BITS_COMPLEX) {
        mach_msg_body_t *body = (mach_msg_body_t *)p;
        mach_msg_port_descriptor_t *d = (mach_msg_port_descriptor_t *)(body + 1);
        for (uint32_t i = 0; i < body->msgh_descriptor_count; i++) {
            if ((char *)(d + i + 1) > end || d[i].type != MACH_MSG_PORT_DESCRIPTOR) {
                mach_msg_destroy(h);
                memset(out, 0, sizeof *out);
                return KERN_INVALID_ARGUMENT;
            }
            if (out->port_count < WHW_MAX_PORTS) out->ports[out->port_count++] = d[i].name;
            else whw_release_right(d[i].name);
        }
        p = (char *)(d + body->msgh_descriptor_count);
    }
    if (out->msg_id != WMH_MSG_ID) return KERN_SUCCESS;   // a notification: no header of ours
    if (p + sizeof(struct wmh_header) > end) {
        for (uint32_t i = 0; i < out->port_count; i++) whw_release_right(out->ports[i]);
        memset(out, 0, sizeof *out);
        return KERN_INVALID_ARGUMENT;
    }
    const struct wmh_header *w = (const struct wmh_header *)p;
    out->kind = w->kind;
    out->serial = w->serial;
    out->payload = w + 1;
    out->payload_size = (size_t)(end - (char *)(w + 1));
    return KERN_SUCCESS;
}

kern_return_t whw_send(mach_port_t to, uint32_t kind, uint32_t serial, mach_port_t carried, mach_msg_type_name_t disposition,
                       const void *payload, size_t size, mach_msg_timeout_t timeout_ms) {
    union { mach_msg_header_t header; char bytes[WHW_MAX_MESSAGE]; } buffer;
    int complex = carried != MACH_PORT_NULL;
    size_t head = sizeof(mach_msg_header_t) + (complex ? sizeof(mach_msg_body_t) + sizeof(mach_msg_port_descriptor_t) : 0);
    size_t total = (head + sizeof(struct wmh_header) + size + 3) & ~(size_t)3;
    if (total > sizeof buffer) return KERN_INVALID_ARGUMENT;
    memset(&buffer, 0, total);
    mach_msg_header_t *h = &buffer.header;
    h->msgh_bits = MACH_MSGH_BITS_REMOTE(MACH_MSG_TYPE_COPY_SEND) | (complex ? MACH_MSGH_BITS_COMPLEX : 0);
    h->msgh_size = (mach_msg_size_t)total;
    h->msgh_remote_port = to;
    h->msgh_id = (mach_msg_id_t)WMH_MSG_ID;
    char *p = (char *)(h + 1);
    if (complex) {
        mach_msg_body_t *body = (mach_msg_body_t *)p;
        body->msgh_descriptor_count = 1;
        mach_msg_port_descriptor_t *d = (mach_msg_port_descriptor_t *)(body + 1);
        d->name = carried;
        d->disposition = disposition;
        d->type = MACH_MSG_PORT_DESCRIPTOR;
        p = (char *)(d + 1);
    }
    struct wmh_header *w = (struct wmh_header *)p;
    w->kind = kind;
    w->serial = serial;
    if (size) memcpy(w + 1, payload, size);
    return mach_msg(h, MACH_SEND_MSG | MACH_SEND_TIMEOUT, (mach_msg_size_t)total, 0, MACH_PORT_NULL, timeout_ms, MACH_PORT_NULL);
}
