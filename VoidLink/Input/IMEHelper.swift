//
//  IMEHelper.swift
//  VoidLink
//
//  Contributed by True砖家 & ginlimeb-ship-it@github on 2026.11.29.
//  All rights reserved.
//


import UIKit
import ObjectiveC

/// Static text-input bridge. UIKit callbacks and per-field state are used on the main thread;
/// only immutable text/event snapshots are passed to the sending queues.
@objc(IMEHelper)
final class IMEHelper: NSObject {
    // Keeps the input field nonempty so we can distinguish Backspace from ordinary input
    // without showing a character in the tvOS system keyboard.
    private static let sentinel = "\u{200B}"

    #if !os(tvOS)
    // Keep state on the input field, rather than sharing it between stream views.
    private static var sentTextKey: UInt8 = 0
    private static var textQueueKey: UInt8 = 0
    private static var pendingFlushKey: UInt8 = 0
    private static var hostComposingKey: UInt8 = 0

    private static let hangulFlushDelay: TimeInterval = 0.8
    private static weak var typingField: UITextField?
    // When on, Hangul goes out as 2-set (두벌식) key presses and the host's own Korean IME
    // composes it, so nothing has to be erased and retyped. The host IME must be in Hangul mode.
    private static let hangulViaHostIMEDefaultsKey = "hangulViaHostIME"
    #endif

    private override init() {
        super.init()
    }

    @objc static func makeInputField() -> KeyboardInputField {
        let field = KeyboardInputField(frame: .zero)
        field.keyboardType = .default
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        #if !os(tvOS)
        _ = textQueue(for: field)
        setSentText("", for: field)
        #endif
        return field
    }

    @objc(resetTextField:)
    static func resetTextField(_ field: UITextField) {
        // Reset text field back to known state
        field.text = sentinel
        #if !os(tvOS)
        setSentText("", for: field)
        #endif
        // Move the insertion point back to the end of the text box
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
    }

    @objc(handleReturn:)
    static func handleReturn(_ field: UITextField) -> Bool {
        #if os(tvOS)
        field.resignFirstResponder()
        field.removeFromSuperview()
        #else
        commit(field)
        textQueue(for: field).async {
            sendUnmodifiedKey(0x0D)
        }
        #endif
        return false
    }

    /// Call on the main thread before other input (toolbar key, touch, widget) goes to the host. That input can
    /// move the host's caret, so the held-back syllable has to arrive first and later typing must not rewrite it.
    @objc static func commitHangul() {
        #if !os(tvOS)
        guard let field = typingField, field.isFirstResponder,
              let last = composedCharacters(field.text ?? "").last, isHangul(last) else { return }
        commit(field)
        // shortcut: waits for queued keys (up to 50 ms each with the host IME), use a shared send queue if that is ever felt
        textQueue(for: field).sync {}
        #endif
    }

    @objc(didEndEditing:)
    static func didEndEditing(_ field: UITextField) {
        #if os(tvOS)
        // tvOS sends the completed system/iPhone Remote input session as one UTF-8 string.
        let text = (field.text ?? "").replacingOccurrences(of: sentinel, with: "")
        field.text = ""
        if !text.isEmpty {
            DispatchQueue.global(qos: .userInitiated).async {
                sendUTF8Text(text)
            }
        }
        #else
        flushHangul(field)
        #endif
    }

    @objc(handleEditingChanged:)
    static func handleEditingChanged(_ field: UITextField) {
        #if !os(tvOS)
        typingField = field
        processText(field, flushing: false)
        #endif
    }

    #if !os(tvOS)
    // Send everything typed so far, including any in-progress composition, and start over
    private static func commit(_ field: UITextField) {
        if field.markedTextRange != nil {
            field.unmarkText()
        }
        flushHangul(field)
        setHostComposing(false, for: field)
        resetTextField(field)
    }

    private static func flushHangul(_ field: UITextField) {
        cancelPendingFlush(for: field)
        processText(field, flushing: true)
    }

    private static func processText(_ field: UITextField, flushing: Bool) {
        var inputText = field.text ?? ""
        let markedRange = field.markedTextRange
        let markedIsHangul = markedRange.map { isHangul(field.text(in: $0) ?? "") } ?? false
        let viaHostIME = UserDefaults.standard.bool(forKey: hangulViaHostIMEDefaultsKey)
        if !flushing { cancelPendingFlush(for: field) }

        // While an IME is composing, the marked text isn't final yet. For most IMEs
        // (Japanese, Chinese) it can contain Latin letters that must not reach the host,
        // so only consider the committed text before it and send the rest once it's
        // committed. Hangul being composed is real text that only gets replaced, so it is
        // sent once typing pauses (or when committed) and the diff below fixes it up.
        var committedOnly = false
        if let markedRange, !(markedIsHangul && (flushing || viaHostIME)) {
            let committedLength = field.offset(from: field.beginningOfDocument, to: markedRange.start)
            guard committedLength > 0, committedLength <= (inputText as NSString).length else { return }
            inputText = (inputText as NSString).substring(to: committedLength)
            committedOnly = true
        }

        let sent = sentText(for: field)
        let previousCharacters = composedCharacters(sent)
        let queue = textQueue(for: field)
        // If the text became empty, the user pressed backspace past our sentinel.
        // Normally the field held only the sentinel, so that's one backspace on the host.
        // If it still held sent text (holding backspace deletes a whole word at once),
        // delete that text on the host instead.
        if inputText.isEmpty {
            // A flush is not a key press, so an empty field must not delete anything.
            if flushing { return }
            let backspaces = max(hostBackspaces(previousCharacters, from: 0, field: field), 1)
            setHostComposing(false, for: field)
            queue.async { sendReplacement(backspaces: backspaces, pressTime: 50_000, hangulKeys: "", text: "", lettersAsText: false) }
            resetTextField(field)
            return
        }

        // Strip our sentinel
        var currentText = inputText.hasPrefix(sentinel)
            ? (inputText as NSString).substring(from: (sentinel as NSString).length)
            : inputText
        let fullText = currentText

        // Hold back the Hangul syllable that may still change until typing pauses, so typing
        // goes out as finished syllables instead of Backspace + rewrite on every key.
        // iOS's Korean keyboard often composes without marked text, so also hold the last
        // character when it's Hangul.
        if !flushing && !viaHostIME {
            if markedIsHangul {
                scheduleFlush(for: field)
            } else if !committedOnly, let last = composedCharacters(currentText).last, isHangul(last) {
                let heldText = (currentText as NSString).substring(to: (currentText as NSString).length - (last as NSString).length)
                // Pure deletions of already-sent text go out right away instead
                let deletingSent = (sent as NSString).length > (heldText as NSString).length && sent.hasPrefix(currentText)
                if !deletingSent {
                    currentText = heldText
                    scheduleFlush(for: field)
                }
            }
        }

        // Some IMEs (like Korean) compose by replacing the characters they just typed
        // (ㅎ -> 하 -> 한), so we can't just send what was appended. Instead, find what
        // changed since the last update and send backspaces for the removed characters
        // followed by the new ones.
        let currentCharacters = composedCharacters(currentText)
        var commonLength = 0
        while commonLength < previousCharacters.count,
              commonLength < currentCharacters.count,
              (previousCharacters[commonLength] as NSString).isEqual(to: currentCharacters[commonLength]) {
            commonLength += 1
        }

        var backspaces = previousCharacters.count - commonLength
        let added = Array(currentCharacters.dropFirst(commonLength))
        var addedText = added.joined()
        var hangulKeys = ""

        if viaHostIME {
            // Split the new text into a leading Hangul run (sent as keys) and the rest
            let run = added.prefix { hangulKeyString($0) != nil }
            let newKeys = hangulKeyString(run.joined()) ?? ""
            let rest = added.dropFirst(run.count).joined()
            let wasComposing = hostComposing(for: field)
            // Keys the host IME already has for the syllable being replaced
            let oldKeys: String? = backspaces == 0 ? "" :
                (backspaces == 1 && wasComposing ? previousCharacters.last.flatMap(hangulKeyString) : nil)

            if let oldKeys, newKeys.hasPrefix(oldKeys) {
                // Typing on: ㅎ -> 하 -> 한 -> 하나 only needs the next key
                backspaces = 0
                hangulKeys = String(newKeys.dropFirst(oldKeys.count))
                addedText = rest
            } else if let oldKeys, backspaces == 1, rest.isEmpty,
                      oldKeys.count == newKeys.count + 1, oldKeys.hasPrefix(newKeys) {
                // Backspace inside the syllable being composed: the host IME removes one jamo too
                addedText = ""
            } else {
                backspaces = hostBackspaces(previousCharacters, from: commonLength, field: field)
                hangulKeys = newKeys
                addedText = rest
            }
            if backspaces > 0 || !hangulKeys.isEmpty || !addedText.isEmpty {
                setHostComposing(addedText.isEmpty && (!hangulKeys.isEmpty || (wasComposing && !newKeys.isEmpty)), for: field)
            }
        }

        setSentText(currentText, for: field)
        if backspaces > 0 || !hangulKeys.isEmpty || !addedText.isEmpty {
            let lettersAsText = !toolbarHasLockedKeys(field)
            let (count, keys, text) = (backspaces, hangulKeys, addedText)
            queue.async {
                // Short press: the host shows the deleted syllable for less time
                sendReplacement(backspaces: count, pressTime: 15_000, hangulKeys: keys, text: text, lettersAsText: lettersAsText)
            }
        }

        // Reset the text field once the user reaches a point where no IME could still
        // be composing (whitespace or punctuation), or if the text gets long.
        // Resetting after every character breaks IMEs that rewrite previous characters.
        let utf16Text = currentText as NSString
        if markedRange == nil, utf16Text.length > 0, fullText == currentText {
            let lastCharacter = utf16Text.character(at: utf16Text.length - 1)
            if utf16Text.length >= 256 ||
                (CharacterSet.whitespacesAndNewlines as NSCharacterSet).characterIsMember(lastCharacter) ||
                (CharacterSet.punctuationCharacters as NSCharacterSet).characterIsMember(lastCharacter) {
                resetTextField(field)
            }
        }
    }
    #endif

    /// Preserve the asynchronous entry point used by the existing UIKeyCommand handlers.
    @objc(sendKeyWithCode:modifierCode:modifiers:)
    static func sendKey(code: UInt16, modifierCode: UInt16, modifiers: UInt8) {
        DispatchQueue.global(qos: .userInitiated).async {
            sendKeyNow(code: code, modifierCode: modifierCode, modifiers: modifiers)
        }
    }

    // Sends the key event synchronously on the calling thread
    private static func sendKeyNow(code: UInt16, modifierCode: UInt16, modifiers: UInt8) {
        let flags = Int8(bitPattern: modifiers)
        // When we want to send a modified key (like uppercase letters) we need to send the
        // modifier ("shift") separately from the key itself.
        if modifiers != 0 {
            LiSendKeyboardEvent(Int16(bitPattern: modifierCode), Int8(KEY_ACTION_DOWN), flags)
        }
        // Let the host know these are not (necessarily) normalized to US English scancodes
        LiSendKeyboardEvent2(Int16(bitPattern: code), Int8(KEY_ACTION_DOWN), flags,
                             Int8(SS_KBE_FLAG_NON_NORMALIZED))
        usleep(50_000)
        LiSendKeyboardEvent2(Int16(bitPattern: code), Int8(KEY_ACTION_UP), flags,
                             Int8(SS_KBE_FLAG_NON_NORMALIZED))
        if modifiers != 0 {
            LiSendKeyboardEvent(Int16(bitPattern: modifierCode), Int8(KEY_ACTION_UP), flags)
        }
    }

    private static func sendUnmodifiedKey(_ code: Int16, pressTime: UInt32 = 50_000) {
        LiSendKeyboardEvent(code, Int8(KEY_ACTION_DOWN), 0)
        usleep(pressTime)
        LiSendKeyboardEvent(code, Int8(KEY_ACTION_UP), 0)
    }

    private static func sendUTF8Text(_ text: String) {
        text.withCString { bytes in
            _ = LiSendUtf8TextEvent(bytes, UInt32(strlen(bytes)))
        }
    }

    #if !os(tvOS)
    private static func sentText(for field: UITextField) -> String {
        objc_getAssociatedObject(field, &sentTextKey) as? String ?? ""
    }

    private static func setSentText(_ text: String, for field: UITextField) {
        objc_setAssociatedObject(field, &sentTextKey, text, .OBJC_ASSOCIATION_COPY_NONATOMIC)
    }

    private static func textQueue(for field: UITextField) -> DispatchQueue {
        if let queue = objc_getAssociatedObject(field, &textQueueKey) as? DispatchQueue {
            return queue
        }
        let queue = DispatchQueue(label: "VoidLink.KeyboardText")
        objc_setAssociatedObject(field, &textQueueKey, queue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return queue
    }

    // Returns true if the string is non-empty and made up only of Hangul syllables and jamo
    private static func isHangul(_ text: String) -> Bool {
        !text.isEmpty && text.utf16.allSatisfy { c in
            (0x1100...0x11FF).contains(c) ||   // Hangul Jamo
            (0x3130...0x318F).contains(c) ||   // Hangul Compatibility Jamo
            (0xA960...0xA97F).contains(c) ||   // Hangul Jamo Extended-A
            (0xAC00...0xD7A3).contains(c) ||   // Hangul Syllables
            (0xD7B0...0xD7FF).contains(c)      // Hangul Jamo Extended-B
        }
    }

    // Splits a string into user-perceived characters (a Hangul syllable or an emoji is one character)
    private static func composedCharacters(_ text: String) -> [String] {
        let text = text as NSString
        var characters: [String] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length),
                                 options: .byComposedCharacterSequences) { substring, _, _, _ in
            if let substring { characters.append(substring) }
        }
        return characters
    }

    private static func hostComposing(for field: UITextField) -> Bool {
        objc_getAssociatedObject(field, &hostComposingKey) as? Bool ?? false
    }

    // Whether the host IME is composing the last syllable we sent
    private static func setHostComposing(_ composing: Bool, for field: UITextField) {
        objc_setAssociatedObject(field, &hostComposingKey, composing, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func cancelPendingFlush(for field: UITextField) {
        (objc_getAssociatedObject(field, &pendingFlushKey) as? DispatchWorkItem)?.cancel()
        objc_setAssociatedObject(field, &pendingFlushKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func scheduleFlush(for field: UITextField) {
        cancelPendingFlush(for: field)
        let item = DispatchWorkItem { [weak field] in
            if let field { flushHangul(field) }
        }
        objc_setAssociatedObject(field, &pendingFlushKey, item, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        DispatchQueue.main.asyncAfter(deadline: .now() + hangulFlushDelay, execute: item)
    }

    private static func toolbarHasLockedKeys(_ field: UITextField) -> Bool {
        (field.inputAccessoryView as? InputAccessoryBar)?.hasLockedKeys ?? false
    }

    // Backspaces that delete sent characters from index `from` on: while the host IME is
    // composing the last one, each backspace removes a single jamo (key) of it.
    private static func hostBackspaces(_ characters: [String], from: Int, field: UITextField) -> Int {
        guard from < characters.count else { return 0 }
        let count = characters.count - from
        if hostComposing(for: field), let last = characters.last, let keys = hangulKeyString(last) {
            return count - 1 + keys.count
        }
        return count
    }

    // BEGIN hangul-keys
    private static let hangulInitialKeys = "r R s e E f a q Q t T d w W c z x v g".components(separatedBy: " ")
    private static let hangulMedialKeys = "k o i O j p u P h hk ho hl y n nj np nl b m ml l".components(separatedBy: " ")
    private static let hangulFinalKeys = [""] + "r R rt s sw sg e f fr fa fq ft fx fv fg a q qt t T d w c z x v g".components(separatedBy: " ")
    private static let hangulCompatKeys = "r R rt s sw sg e E f fr fa fq ft fx fv fg a q Q qt t T d w W c z x v g".components(separatedBy: " ") + hangulMedialKeys

    // The 2-set keys for a run of Hangul, or nil if any character can't be typed that way
    private static func hangulKeyString(_ text: String) -> String? {
        var keys = ""
        for c in text.utf16 {
            switch c {
            case 0xAC00...0xD7A3:
                let index = Int(c) - 0xAC00
                keys += hangulInitialKeys[index / (21 * 28)] + hangulMedialKeys[index / 28 % 21] + hangulFinalKeys[index % 28]
            case 0x3131...0x3163:
                keys += hangulCompatKeys[Int(c) - 0x3131]
            default:
                return nil
            }
        }
        return keys
    }
    // END hangul-keys

    private static func isASCIILetter(_ c: UInt16) -> Bool {
        (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c)
    }

    /// Called only on this field's serial text queue.
    /// lettersAsText: send ASCII letters as UTF-8 too, so a host IME in Hangul mode doesn't turn them
    /// into Hangul. Pass false while a toolbar modifier is held, since shortcuts need real key events.
    private static func sendReplacement(backspaces: Int, pressTime: UInt32, hangulKeys: String, text: String, lettersAsText: Bool) {
        for _ in 0..<backspaces { sendUnmodifiedKey(0x08, pressTime: pressTime) }
        sendKeys(hangulKeys)
        guard !text.isEmpty else { return }
        // Check if any characters exist which can't be represented in a basic key event
        if text.utf16.contains(where: {
            KeyboardSupport.translateKeyEvent($0, with: []).keycode == 0 || (lettersAsText && isASCIILetter($0))
        }) {
            // We found an unknown key, so send the entire string as UTF-8
            sendUTF8Text(text)
        } else {
            // We didn't find any unknown characters, so send them all as basic key events
            sendKeys(text)
        }
    }

    private static func sendKeys(_ text: String) {
        for c in text.utf16 {
            let event = KeyboardSupport.translateKeyEvent(c, with: [])
            sendKeyNow(code: event.keycode, modifierCode: event.modifierKeycode, modifiers: event.modifier)
        }
    }
    #endif
}
