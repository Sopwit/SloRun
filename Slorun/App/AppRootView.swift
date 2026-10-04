//
//  AppRootView.swift
//  Slorun
//
//  Created by Emir Demirtaş on 4.10.2026.
//

import SwiftUI

struct AppRootView: View {
    var body: some View {
        VStack {
            Image(systemName: "globe")
                .imageScale(.large)
                .foregroundStyle(.tint)
            Text("Merhaba, Yusuf")
        }
        .padding()
    }
}

#Preview {
    AppRootView()
}
