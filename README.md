# Raidboard for iOS

Native SwiftUI adaptation of [Raidboard for Android](https://github.com/phil1998n/Raidboard) by Philipp Niebler. This development snapshot runs on iOS 18 or later. It is an offline demo in English, German and Spanish. It needs no account, server address or key.

## Run the demo

Open `Raidboard.xcodeproj`, select the **Raidboard** scheme and an iPhone simulator, then run the app. Choose **Open demo**. The gear on Overview opens Settings. Scroll to About to check the version.

- **Storage** shows array usage, selectable drives, pools, parity history and shares. Choose the second column to inspect a sleeping drive.
- **Containers** supports name search, status and update filters, pinned items, sizes and logs. The update flow is a local simulation. It never installs software.
- **VMs** and **Manage** show sample services and the actions available to each demo profile. Switch to Demo-Studio to check restricted access.

The samples are synthetic. Real connections, server actions and notification delivery are outside this snapshot.

## Verify the build

This snapshot contains the app, Xcode project, tests and scripts from local source commit `f27e961da69c5eb79275878b77ade6e192f57aa0`. It has its own Git history. Version **0.1.0 (4)** was checked using Xcode 27.3 and an iPhone 12 mini simulator on iOS 27.3. The simulator tests do not require a signing identity.

Use **Product → Test** in Xcode. For serial command-line checks, first create a dedicated iPhone 12 mini simulator named **Raidboard Mini** with the iOS 27.3 runtime installed. Close the Simulator window and stop other simulators before starting the script.

```sh
Scripts/regression.sh mini
python3 -B -m unittest discover -s Scripts -p test_inventory.py
```

The script verifies the XCTest inventory and writes the local results under `.local/`. No profiles, signing certificates, application builds or device logs are distributed here.

## Attribution

Copyright © 2026 Philipp Niebler. See [GPL-3.0-only](LICENSE) and [additional terms](ADDITIONAL-TERMS.md). This branch contains a modified implementation for iOS. The project name and icon are subject to the additional terms.

The tower and welcome illustrations are Raidboard project artwork. The three WebP illustrations match Android 1.3 at `8d50cbc`. The seven program logos are monochrome vector paths from the Android project's [Simple Icons](https://simpleicons.org) assets. They identify the sample programs. The logos and names are trademarks of their respective owners. Other controls use SF Symbols supplied by iOS.

Unraid® is a registered trademark of Lime Technology, Inc. Raidboard is an independent project.
