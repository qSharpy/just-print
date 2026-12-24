import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    IncomingFiles.shared.attach(messenger)
    // A print in progress keeps the phone from locking itself, which would stop the app.
    FlutterMethodChannel(name: "just_print/screen", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "keepOn" else { return result(FlutterMethodNotImplemented) }
      UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
      result(nil)
    }
    // The app shows its version. Installing updates is for Android only.
    FlutterMethodChannel(name: "just_print/update", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "version" else { return result(FlutterMethodNotImplemented) }
      result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
  }
}
