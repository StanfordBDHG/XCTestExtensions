//
// This source file is part of the Stanford XCTestExtensions open-source project
//
// SPDX-FileCopyrightText: 2022 Stanford University and the project authors (see CONTRIBUTORS.md)
//
// SPDX-License-Identifier: MIT
//

import XCTest


extension XCUIApplication {
    /// The bundle identifier for the home screen for the specific platform.
    ///
    /// E.g., `com.apple.springboard` on iOS.
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    public static var homeScreenBundle: String {
        #if os(visionOS)
        "com.apple.RealityLauncher"
        #elseif os(tvOS)
        "com.apple.pineboard"
        #elseif os(iOS)
        "com.apple.springboard"
        #else
        preconditionFailure("Unsupported platform.")
        #endif
    }
    
    private static var visionOS2: Bool {
        #if os(visionOS)
        if #available(visionOS 2.0, *) {
            true
        } else {
            false
        }
        #else
        false
        #endif
    }

    /// Deletes the application from the iOS springboard (iOS home screen) and launches it after it has been deleted and reinstalled.
    /// - Parameter appName: The name of the application as displayed on the springboard (iOS home screen).
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    public func deleteAndLaunch(withSpringboardAppName appName: String) {
        self.delete(app: appName)
        self.launch()
    }
    
    /// Delete the application from the home screen.
    ///
    /// Deletes the application from the iOS Springboard, visionOS RealityLauncher or tvOS Pineboard.
    /// - Parameter appName: The springboard name of the application.
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    public func delete(app appName: String) { // swiftlint:disable:this function_body_length
        self.terminate()

        let springboard = XCUIApplication(bundleIdentifier: Self.homeScreenBundle)
        
        #if os(visionOS)
        springboard.launch() // springboard is in `runningBackgroundSuspended` state on visionOS. So we need to launch it not just activate
        #else
        springboard.activate()
        #endif
        #if os(iOS)
        // The springboard can come up in another state, e.g., showing the app switcher; pressing home shows the first home screen page.
        XCUIDevice.shared.press(.home)
        #endif
        
        #if os(visionOS)
        // The visionOS 26 home screen no longer groups its icons in a "Home screen icons" element.
        let homeScreenIcons = springboard.icons
        #else
        let homeScreenIcons = springboard.otherElements["Home screen icons"].icons
        #endif

        // Wait for the home screen to show its icons before searching it.
        _ = homeScreenIcons.firstMatch.waitForExistence(timeout: 10.0)

        var missedDeletePrompts = 0

        // There might be multiple apps installed with the same name (e.g., we use "TestApp" a lot), so delete all of them
        while missedDeletePrompts < 3, let icon = Self.findVisibleIcon(named: appName, in: homeScreenIcons, on: springboard) {
            // Count via `springboard.icons`, which doesn't fail if the "Home screen icons" element is briefly missing.
            let remainingIcons = springboard.icons.matching(identifier: appName).count

            let pressedIconIdentifier = icon.identifier
            #if os(visionOS)
            icon.press(forDuration: 1)
            #else
            icon.press(forDuration: 1.5)
            #endif
            
            if XCUIApplication.visionOS2 {
                // VisionOS 2.0 changed the behavior how apps are deleted, showing a delete button above the app icon.
                // Every icon shows a delete button while editing the home screen, so only look at the one that was pressed.
                // Edit mode also shows the edges of the neighboring pages, which shifts the icon indices.
                // Look the pressed icon up by its unique identifier (the bundle identifier on visionOS) to tap the right delete button.
                let deleteButton = homeScreenIcons[pressedIconIdentifier].buttons["Delete"]
                XCTAssert(deleteButton.wait(for: \.isHittable, toEqual: true, timeout: 5.0))
                Self.waitUntilSettled(deleteButton)
                deleteButton.tap()
            } else { // iPhone / iPad / visionOS 1
                if !springboard.collectionViews.buttons["Remove App"].waitForExistence(timeout: 5) {
                    if springboard.state != .runningForeground {
                        // The long press did not work, let's launch the springboard again and then try long pressing the app icon again.
                        springboard.activate()
                        XCTAssert(springboard.wait(for: .runningForeground, timeout: 2.0))
                        XCTAssert(icon.isHittable)
                        icon.press(forDuration: 1.75)
                    }
                    if springboard.collectionViews.buttons["Options"].exists {
                        // We long-pressed the app icon, and the "Remove App" button isn't showing up, but an "Options" button is.
                        // Sometimes, for reasons probably not known to anyone, the home screen will put the "Remove App" button into
                        // an "Options" submenu, instead of placing it in the root of the menu.
                        // So we first need to navigate to that submenu, and then try again
                        springboard.collectionViews.buttons["Options"].tap()
                        XCTAssert(springboard.buttons["Remove App"].waitForExistence(timeout: 5))
                    }
                }
                guard springboard.buttons["Remove App"].waitForExistence(timeout: 2.0) else {
                    XCTFail("The context menu of \"\(appName)\" did not show a \"Remove App\" button.")
                    return
                }
                springboard.buttons["Remove App"].tap()
            }

            #if os(visionOS)
            guard Self.confirmDeletionOnVisionOS(of: appName, missedPrompts: &missedDeletePrompts) else {
                // Relaunch the home screen to reset its state and try again.
                springboard.launch()
                continue
            }
            #else
            XCTAssert(springboard.alerts["Remove “\(appName)”?"].buttons["Delete App"].waitForExistence(timeout: 10.0))
            springboard.alerts["Remove “\(appName)”?"].buttons["Delete App"].tap()
            XCTAssert(springboard.alerts["Delete “\(appName)”?"].buttons["Delete"].waitForExistence(timeout: 10.0))
            springboard.alerts["Delete “\(appName)”?"].buttons["Delete"].tap()
            #endif

            // If the app had health data stored, deleting the app will show an alert, which we need to dismiss.
            // We also use this check to provide a 5 second timeout for the app to be deleted.
            let alertTitle = "There is data from “\(appName)” saved in Health"
            if springboard.alerts[alertTitle].waitForExistence(timeout: 5.0) {
                springboard.alerts[alertTitle].buttons["OK"].tap()
            }

            // Give the deleted icon time to disappear so that the next search doesn't find it again.
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline {
                if springboard.icons.matching(identifier: appName).count < remainingIcons {
                    break
                }
                usleep(250_000)
            }
        }
    }
}


extension XCUIApplication {
    #if os(visionOS)
    /// Confirms the deletion prompt on visionOS. Returns `false` if the prompt did not appear.
    ///
    /// The icons rearrange after each deletion, so the tap on the delete button can miss.
    private static func confirmDeletionOnVisionOS(of appName: String, missedPrompts: inout Int) -> Bool {
        // alerts are running in their own process on visionOS (lol). Took me literally 3 hours.
        let notifications = visionOSNotifications
        guard notifications.staticTexts["Delete “\(appName)”?"].waitForExistence(timeout: 5.0) else {
            missedPrompts += 1
            if missedPrompts >= 3 {
                XCTFail("The delete confirmation for \"\(appName)\" did not appear.")
            }
            return false
        }
        XCTAssert(notifications.buttons["Delete"].waitForExistence(timeout: 2.0))
        notifications.buttons["Delete"].tap() // currently no better way of hitting some "random" delete button.
        return true
    }
    #endif

    /// Waits until an element stops moving, e.g., while the icons rearrange after a deletion.
    private static func waitUntilSettled(_ element: XCUIElement, timeout: TimeInterval = 3.0) {
        let deadline = Date().addingTimeInterval(timeout)
        var lastFrame = element.frame
        while Date() < deadline {
            usleep(300_000)
            let frame = element.frame
            if frame == lastFrame {
                return
            }
            lastFrame = frame
        }
    }

    /// Finds an icon with the given name that is currently on screen, paging through the home screen if needed.
    ///
    /// Several apps can share a name (most Spezi packages ship a "TestApp"), which can push an icon onto a later page.
    /// The home screen also remembers the last page shown, so the search starts from the first page when the page indicator is available.
    /// Returns `nil` if there is no icon with the given name on any page.
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    private static func findVisibleIcon(named name: String, in icons: XCUIElementQuery, on springboard: XCUIApplication) -> XCUIElement? {
        func visibleIcon() -> XCUIElement? {
            icons.matching(identifier: name).allElementsBoundByIndex.first { icon in
                // Only query `isHittable` for icons within the screen bounds, since it can record a failure for off-screen elements.
                // Require the whole icon to be on screen; icons of neighboring pages can peek in at the edges.
                let frame = icon.frame
                return !frame.isEmpty && springboard.frame.contains(frame) && icon.isHittable
            }
        }

        if let icon = visibleIcon() {
            return icon
        }

        #if os(iOS)
        // The iOS home screen exposes the icons of all pages, so there is no need to page if none matches.
        guard icons.matching(identifier: name).firstMatch.exists else {
            return nil
        }
        #endif

        // Without a page indicator, assume the first page, and on iOS page through up to 10 pages.
        #if os(iOS)
        let pages = homeScreenPages(of: springboard) ?? (current: 1, total: 10)
        #else
        let pages = homeScreenPages(of: springboard) ?? (current: 1, total: 1)
        #endif
        // Return to the first page; swiping right on the first page would open the Today view instead.
        for _ in 0..<max(pages.current - 1, 0) {
            turnPage(of: springboard, icons: icons, forward: false)
        }
        let maxSwipes = pages.total - 1

        for swipe in 0...maxSwipes {
            if swipe > 0 {
                turnPage(of: springboard, icons: icons, forward: true)
            }
            // Give the page transition a moment to settle before checking the icons on the new page.
            // This polls instead of using an `XCTWaiter`, which can interrupt a running query and record a failure.
            let deadline = Date().addingTimeInterval(1.0)
            repeat {
                if let icon = visibleIcon() {
                    return icon
                }
                usleep(200_000)
            } while Date() < deadline
        }
        #if os(iOS)
        XCTFail("Could not find a visible \"\(name)\" icon on any home screen page.")
        #endif
        return nil
    }

    /// Shows the next (or previous) home screen page.
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    private static func turnPage(of springboard: XCUIApplication, icons: XCUIElementQuery, forward: Bool) {
        #if os(visionOS)
        // Gestures on the launcher application itself fail on visionOS ("invalid scene ID"), so swipe on an icon of the current page.
        let surface = icons.firstMatch
        #else
        let surface: XCUIElement = springboard
        #endif
        let pageBefore = homeScreenPages(of: springboard)?.current
        if forward {
            surface.swipeLeft()
        } else {
            surface.swipeRight()
        }
        #if os(visionOS)
        // If the page indicator didn't change, drag across the page instead.
        guard let pageBefore else {
            return
        }
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if homeScreenPages(of: springboard)?.current != pageBefore {
                break
            }
            usleep(200_000)
        }
        if homeScreenPages(of: springboard)?.current == pageBefore {
            let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: forward ? -600 : 600, dy: 0)))
        }
        #endif
    }

    /// Reads the current page and the total number of pages from the home screen page indicator, e.g., "Page 2 of 3".
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    private static func homeScreenPages(of springboard: XCUIApplication) -> (current: Int, total: Int)? {
        let indicator = springboard.pageIndicators.firstMatch
        guard indicator.exists, let value = indicator.value as? String else {
            return nil
        }
        let numbers = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count == 2 else {
            return nil
        }
        return (numbers[0], numbers[1])
    }
}
