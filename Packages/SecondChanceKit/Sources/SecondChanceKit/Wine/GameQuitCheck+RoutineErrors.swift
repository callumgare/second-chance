//
//  GameQuitCheck+RoutineErrors.swift
//  Shared
//
//  Generated from Modules/wine/routine-errors.yaml,
//  Modules/steam/routine-errors.yaml and Modules/big-fish/routine-errors.yaml
//  by `sc generate`. Don't edit it: change the modules' data and run
//  that again. A test fails when this file isn't what the data makes.

nonisolated extension GameQuitCheck {
    /// Wine's err: lines that say nothing is wrong (the wine module's).
    static let routineErrors = [
        // this Wine has no Vulkan, and carries on without it
        ":err:vulkan:",
        // a note that a 32-bit game runs in wow64 mode
        ":err:environ:init_peb",
        // a USB device that isn't a game controller
        ":err:hid:",
        // network sign-in, unused
        ":err:winediag:ntlm_check_version",
        // network sign-in, unused
        ":err:ntlm:",
        // network sign-in, unused
        ":err:kerberos:",
        // Wine's desktop restoring the saved mode as it starts, refused on a 120
        // Hz display (the emulated modes are 60 Hz). A game asking for its own
        // mode names the display instead.
        "NtUserChangeDisplaySettings Changing (null) display settings",
        // A game's music played through Windows' media stack, stopped as the
        // game quits: Iji logs it on every quit from its own menu.
        ":err:quartz:send_buffer Failed to get a sample",
        // The same media stack waiting for its buffers back as it stops, as the
        // game quits: Iji logs it just before the send_buffer line on Wine 11.
        ":err:quartz:BaseMemAllocator_Decommit Waiting",
        // Wine 10's DirectMusic synthesiser stopping as it should, as a game
        // quits: it logs this on every stop (Iji, from its own menu).
        ":err:dmsynth:synth_sink_render_thread WaitForMultipleObjects returned 0",
        // The synthesiser falling behind for a moment: a click in the sound, not
        // a failure.
        ":err:dmsynth:synth_sink_write_data Underrun detected",
        // The same on Wine 11, which renamed the function: Iji logs it while
        // loading its sounds.
        ":err:dmsynth:synth_sink_wait_write Underrun detected",
        // DirectDraw drawing to a window that's changing size or closing:
        // Webmaster logs it as it starts, between screens and as it quits from
        // its own menu.
        ":err:ddraw:ddraw_surface_update_frontbuffer Failed to blit to/from screen",
        // wined3d resetting a Direct3D device whose texture the game still has
        // locked, as the later Nancy Drew games do on every return from another
        // app: they carry on, but one that quits from its own menu straight
        // after coming back looked like it had crashed.
        ":err:d3d:resource_unload Resource",
        // Direct3D putting back the display mode of a display that was unplugged
        // while the game ran, as the game quits or is switched away from: White
        // Wolf, quit from its own menu after its external display was unplugged,
        // looked like it had crashed.
        ":err:d3d:wined3d_restore_display_modes Failed to read the current display mode",
        // The same refusal reported by the swapchain that asked for it
        // (wined3d_swapchain_cleanup, wined3d_swapchain_activate).
        "Failed to restore display mode",
        // Wine looking up a display that was unplugged while the game ran: it
        // logs this on every display change after, and as the game quits.
        ":err:system:find_monitor_from_path Failed to find monitor",
    ]

    /// What Steam logs as it starts, as well, for a game launched through it (the steam module's).
    static let routineSteamErrors = [
        // Windows notification and pen APIs Wine lacks
        ":err:combase:RoGetActivationFactory",
        // COM classes Steam asks for that Wine lacks
        ":err:ole:",
        // Steam's graphics probe, which needs a DLL it doesn't ship
        "gldriverquery.exe",
    ]

    /// What Big Fish's Game Manager logs, as well, for a game it starts (the big-fish module's).
    static let routineBigFishErrors = [
        // the Game Manager's window (Chromium) redrawing, in bursts that come
        // with a fullscreen game quitting: a free trial of White Wolf quit from
        // its own menu 0.6 s after one, and was taken for a failure
        "wined3d_check_gl_call >>>>>>> GL_INVALID_FRAMEBUFFER_OPERATION",
        // the Game Manager's window (Chromium) setting up its drawing as it
        // starts
        "wined3d_context_gl_set_pixel_format",
        // the Game Manager's window (Chromium) drawing to a window it has hidden
        "wined3d_context_gl_update_window",
    ]
}
