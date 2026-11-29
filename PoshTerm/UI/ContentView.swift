//
//  ContentView.swift
//  PoshTerm
//
//  Порожнє вікно застосунку (версія v0.1). Термінал з'явиться в лабі 3.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "terminal")
                .imageScale(.large)
                .font(.system(size: 40))
            Text("Hello, world!")
            Text("PoshTerm v0.1")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(minWidth: 480, minHeight: 300)
    }
}

#Preview {
    ContentView()
}
