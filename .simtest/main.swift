import UIKit
let KEY_ACTION_DOWN: Int32 = 3, KEY_ACTION_UP: Int32 = 4, SS_KBE_FLAG_NON_NORMALIZED: Int32 = 1
let lock = NSLock(); var sent: [String] = []
func rec(_ s: String) { lock.lock(); sent.append(s); lock.unlock() }
@discardableResult func LiSendKeyboardEvent(_ k: Int16, _ a: Int8, _ m: Int8) -> Int32 { if Int32(a) == KEY_ACTION_DOWN { rec("key\(String(k, radix: 16))") }; return 0 }
@discardableResult func LiSendKeyboardEvent2(_ k: Int16, _ a: Int8, _ m: Int8, _ f: Int8) -> Int32 { LiSendKeyboardEvent(k, a, m) }
func LiSendUtf8TextEvent(_ p: UnsafePointer<CChar>, _ n: UInt32) -> Int32 { rec(String(cString: p)); return 0 }
struct KeyEvent { var keycode: UInt16 = 0, modifierKeycode: UInt16 = 0, modifier: UInt8 = 0 }
enum KeyboardSupport { static func translateKeyEvent(_ c: UInt16, with: UIKeyModifierFlags) -> KeyEvent {
    c < 128 ? KeyEvent(keycode: (0x61...0x7A).contains(c) ? c - 32 : c) : KeyEvent() } }
class KeyboardInputField: UITextField {}
class InputAccessoryBar: UIView { var hasLockedKeys = false }
func log(_ s: String) { print("SIM " + s); fflush(stdout) }
func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }

class StreamVC: UIViewController {
    let field = IMEHelper.makeInputField()
    var lastLandscape: Bool?
    var announced: Bool?
    @objc func changed(_ f: UITextField) { IMEHelper.handleEditingChanged(f) }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .gray; view.addSubview(field)
        field.addTarget(self, action: #selector(changed), for: .editingChanged)
        for (n, t) in [(UIResponder.keyboardWillShowNotification, "willShow"), (UIResponder.keyboardWillHideNotification, "willHide"), (UIResponder.keyboardWillChangeFrameNotification, "willChangeFrame")] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { note in
                log("  \(t) end=\(note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] ?? "-") firstResponder=\(self.field.isFirstResponder)") }
        }
    }
    override func viewWillTransition(to size: CGSize, with c: UIViewControllerTransitionCoordinator) {
        log("  viewWillTransition \(size)"); announced = size.width > size.height
        super.viewWillTransition(to: size, with: c)
        c.animate(alongsideTransition: nil) { _ in after(0.05) { log("  settled+50ms (app rebuilds input field here) firstResponder=\(self.field.isFirstResponder)") } }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); let l = view.bounds.width > view.bounds.height
        if let p = lastLandscape, p != l { log("  layout orientation changed to \(view.bounds.size) announcedByTransition=\(announced == l)") }
        lastLandscape = l
    }
    func type(_ s: String) { field.insertText(s) }
    func rotate(_ m: UIInterfaceOrientationMask) { view.window!.windowScene!.requestGeometryUpdate(.iOS(interfaceOrientations: m)) { log("  rotate error \($0)") } }
    func otherInput(_ name: String) {
        #if FIXED
        IMEHelper.commitHangul()
        #endif
        rec(name)
    }
    func take() -> String { lock.lock(); defer { sent = []; lock.unlock() }; return sent.joined(separator: " | ") }
}
class Full: UIViewController { override func viewDidLoad() { view.backgroundColor = .blue } }

class App: UIResponder, UIApplicationDelegate {
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool { true }
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: s.role); c.delegateClass = Scene.self; return c }
}
class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ s: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        let w = UIWindow(windowScene: s as! UIWindowScene), v = StreamVC()
        w.rootViewController = UINavigationController(rootViewController: v); w.makeKeyAndVisible(); window = w
        var t = 2.0
        func step(_ wait: Double, _ f: @escaping () -> Void) { after(t, f); t += wait }
        step(2) { log("OPEN KEYBOARD"); IMEHelper.resetTextField(v.field); _ = v.field.becomeFirstResponder(); let b = InputAccessoryBar(frame: CGRect(x: 0, y: 0, width: 100, height: 44)); v.field.inputAccessoryView = b; v.field.reloadInputViews() }
        step(1.5) { _ = v.take(); v.type("안"); v.type("녕"); v.otherInput("TAB") }
        step(0) { log("T1 안녕+TAB at once: \(v.take())") }
        step(1.5) { v.type("가") }
        step(1.2) { v.otherInput("TAB"); v.field.deleteBackward(); v.type("각") }
        step(0) { log("T2 가, pause, TAB, then the IME rewrites 가->각: \(v.take()) field=\((v.field.text ?? "").replacingOccurrences(of: "\u{200B}", with: "_"))") }
        step(1.5) { IMEHelper.resetTextField(v.field); _ = v.take(); v.type("h"); v.type("i"); v.otherInput("TAB") }
        step(1.2) { log("T3 hi+TAB: \(v.take())") }
        step(1.5) { IMEHelper.resetTextField(v.field); _ = v.take(); v.type("안"); v.type("녕") }
        step(0) { log("T4 안녕 only: \(v.take())") }
        step(1) { IMEHelper.resetTextField(v.field); _ = v.take(); v.type("안"); _ = IMEHelper.handleReturn(v.field) }
        step(0) { log("T5 안+Return: \(v.take())") }
        step(1) { UserDefaults.standard.set(true, forKey: "hangulViaHostIME"); IMEHelper.resetTextField(v.field); _ = v.take(); v.type("녕"); v.otherInput("TAB") }
        step(0) { log("T6 host-IME 녕+TAB: \(v.take())"); UserDefaults.standard.set(false, forKey: "hangulViaHostIME") }
        step(4) { log("ROTATE landscape, keyboard open"); v.rotate(.landscapeRight) }
        step(4) { log("ROTATE portrait, keyboard open"); v.rotate(.portrait) }
        step(2) { log("CLOSE"); v.field.resignFirstResponder() }
        step(2) { log("PRESENT fullscreen"); let f = Full(); f.modalPresentationStyle = .fullScreen; v.present(f, animated: false) }
        step(4) { log("ROTATE landscape under fullscreen"); v.rotate(.landscapeRight); v.presentedViewController?.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) }
        step(3) { log("DISMISS"); v.dismiss(animated: false) }
        step(0) { log("FINAL stream size \(v.view.bounds.size)"); exit(0) }
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(App.self))
