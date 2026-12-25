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
    // A print in progress keeps the phone from locking itself, which would stop the app.
    FlutterMethodChannel(name: "just_print/screen", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "keepOn" else { return result(FlutterMethodNotImplemented) }
      UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
      result(nil)
    }
    IncomingFiles.shared.attach(messenger)
    FlutterMethodChannel(name: "just_print/web", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "open", let text = call.arguments as? String, let url = URL(string: text) else {
        return result(FlutterMethodNotImplemented)
      }
      UIApplication.shared.open(url) { opened in
        result(opened ? nil : FlutterError(code: "web", message: "Not opened", details: nil))
      }
    }
    // The app shows its version. Installing updates is for Android only.
    FlutterMethodChannel(name: "just_print/update", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "version" else { return result(FlutterMethodNotImplemented) }
      result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
  }
}
