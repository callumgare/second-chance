/*
 * wine_host_wire.h -- the Mach half of hosting Wine's app-embedded Mac
 * driver (winemac.drv in host mode): checking in the service, the port set every
 * connection's port joins, and sending and receiving one message of the
 * protocol (app_embedded_protocol.h, copied from wine-mac-binaries).
 * Swift's WineHostService is the rest; this is only what's awkward from
 * Swift (descriptors, trailers, the bootstrap calls).
 */
#ifndef WINE_HOST_WIRE_H
#define WINE_HOST_WIRE_H

#include <mach/mach.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include "app_embedded_protocol.h"

/* The biggest message either side sends, with room to spare. */
#define WHW_MAX_MESSAGE 8192u
/* Port descriptors a received message may carry (the protocol sends one). */
#define WHW_MAX_PORTS 4u

/* One received message. Its ports are rights now the receiver's, to pass on
 * or release with whw_release_right. payload points into the buffer given
 * to whw_receive. */
typedef struct {
    pid_t       pid;            /* the sender, from the audit trailer */
    uid_t       euid;
    mach_port_t local;          /* the port it came in on */
    uint32_t    msg_id;         /* WMH_MSG_ID, or a Mach notification's id */
    uint32_t    kind, serial;   /* struct wmh_header's, for a WMH_MSG_ID message */
    const void *payload;        /* after struct wmh_header */
    size_t      payload_size;
    uint32_t    port_count;
    mach_port_t ports[WHW_MAX_PORTS];
} whw_message;

/* The service named `name`, checked in with launchd: its receive right. */
kern_return_t whw_check_in(const char *name, mach_port_t *service);
/* A send right to a service someone checked in (the driver's side; tests). */
kern_return_t whw_look_up(const char *name, mach_port_t *port);

/* A port set, and moving a receive right into it. */
kern_return_t whw_port_set(mach_port_t *set);
kern_return_t whw_add_to_set(mach_port_t set, mach_port_t port);

/* A new receive right in `set` for one connection, which sends itself
 * MACH_NOTIFY_NO_SENDERS once the last send right made from it goes. */
kern_return_t whw_connection_port(mach_port_t set, mach_port_t *port);
/* A receive right with nothing else: the driver's side of a connection (tests). */
kern_return_t whw_receive_port(mach_port_t *port);
/* Takes a receive right out of its set and destroys it. */
void whw_destroy_port(mach_port_t port);
/* Drops one send (or send-once) right this task holds. */
void whw_release_right(mach_port_t port);
/* Drops the port set itself. */
void whw_destroy_set(mach_port_t set);

/* The executable `pid` runs (proc_pidpath): its length, or 0. */
int whw_pid_path(pid_t pid, char *buffer, uint32_t size);

/* Waits up to `timeout_ms` for a message on `port` (a port or a set) and
 * locates its parts in `out`. MACH_RCV_TIMED_OUT when none came. A message
 * of the protocol too short for its header is KERN_INVALID_ARGUMENT, its
 * rights already released. */
kern_return_t whw_receive(mach_port_t port, void *buffer, size_t capacity, mach_msg_timeout_t timeout_ms, whw_message *out);

/* Sends one message of the protocol: kind, serial and the payload. With
 * `carried` not MACH_PORT_NULL, it goes as one port descriptor with
 * `disposition` (MACH_MSG_TYPE_MAKE_SEND for a receive right of ours,
 * MACH_MSG_TYPE_COPY_SEND / MOVE_SEND for a send right). Gives up after
 * `timeout_ms` if the receiver's queue is full. */
kern_return_t whw_send(mach_port_t to, uint32_t kind, uint32_t serial, mach_port_t carried, mach_msg_type_name_t disposition,
                       const void *payload, size_t size, mach_msg_timeout_t timeout_ms);

#endif /* WINE_HOST_WIRE_H */
