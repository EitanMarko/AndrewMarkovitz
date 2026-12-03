# ProductiviMe iOS

Native SwiftUI app for planning activities, generating daily schedules, tracking completion, and setting productivity goals with optional incentives.

## Open the app

Open `ProductiviMe.xcodeproj` in Xcode and select the `ProductiviMe` scheme. Choose an iOS simulator or configure your signing team for a physical device. The current project deployment target is iOS 26.5.

## Regression checks

From this directory, run:

```sh
bash Tests/run-tests.sh
```

See `Tests/README.md` for additional manual UI checks. App data is stored locally using UserDefaults.

## Faster launch checks

Choose the **ProductiviMe Fast Launch** scheme in Xcode to run an optimized Release build without attaching LLDB. The first build can take longer, but it avoids debugger startup overhead when opening the app. The regular ProductiviMe scheme remains available for breakpoints and debugging. You can also launch the installed app directly from the simulator Home Screen.

The launch screen has no timer or forced wait; iOS dismisses it when the app is ready. Test data stays in the app container for the selected simulator, not in this repository. Switching simulators creates a separate data store.
