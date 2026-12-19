//
//  IconLabWindow.swift
//  SecondChance
//
//  Debug ▸ Icon Lab…: designing the icons the program bundles ship, in a
//  window of its own. A tool for us, not something a player sees.

import SwiftUI

struct IconLabWindow: View {
    static let id = "icon-lab"

    let host: IconLabHost

    var body: some View {
        IconLabWebView(host: host)
            .onAppear { host.startIfNeeded() }
            .onDisappear { host.releaseMemory() }
            .frame(minWidth: 900, minHeight: 600)
    }
}
