//
//  ContentView.swift
//  AI_Agent_Chat
//
//  Created by cyy on 11/11/26.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        ChatScreen(session: .demo(), factory: DefaultChatViewFactory())
    }
}

#Preview {
    ContentView()
}
