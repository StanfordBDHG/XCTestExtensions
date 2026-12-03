//
// This source file is part of the Stanford XCTestExtensions open-source project
//
// SPDX-FileCopyrightText: 2022 Stanford University and the project authors (see CONTRIBUTORS.md)
//
// SPDX-License-Identifier: MIT
//

import SwiftUI
import XCTestApp


@main
struct TestApp: App {
    /// Whether this is the first launch since the app was installed, so UI tests can check that deleting the app worked.
    private let isFirstLaunch: Bool = {
        let key = "hasLaunchedBefore"
        defer {
            UserDefaults.standard.set(true, forKey: key)
        }
        return !UserDefaults.standard.bool(forKey: key)
    }()

    var body: some Scene {
        WindowGroup {
            TestAppTestsView(tests: TestAppTestCaseEnum.self)
                .safeAreaInset(edge: .bottom) {
                    Text(isFirstLaunch ? "First launch" : "Relaunch")
                        .font(.caption)
                }
        }
    }
}
