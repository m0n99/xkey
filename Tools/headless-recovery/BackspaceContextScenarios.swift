import Foundation

func exhaustEmptyHistory(_ engine: VNEngine) {
    let result = engine.processBackspace()
    check(!result.shouldConsume, "empty backspace passes through")
    check(engine.cursorMovedSinceReset && !engine.bufferDesyncDetected,
          "exhausted history creates soft uncertainty, not hard desync")
    check(engine.needsBackspaceContextProof, "empty backspace requests proof")
}

func backspaceProducerScenarios() {
    let engine = makeEngine()
    exhaustEmptyHistory(engine)
    for _ in 0..<4 {
        check(!engine.processBackspace().shouldConsume, "repeated empty backspace passes through")
        check(engine.needsBackspaceContextProof && !engine.bufferDesyncDetected,
              "repeated empty backspace remains soft")
    }
    var screen = ""
    for key in "abc" { press(key, engine: engine, screen: &screen) }
    check(engine.needsBackspaceContextProof, "newly typed owned word still needs proof")
    let exact = report(screen, engine)
    check(engine.recoverCaretWord(exact, nativeBackspaceProof: true) == .validated,
          "exact owned word validates without field-start metadata")
    check(!engine.needsBackspaceContextProof && !engine.cursorMovedSinceReset,
          "owned word proof clears soft uncertainty")
}

func backspaceBoundaryScenarios() {
    for text in ["", " old"] {
        let engine = makeEngine()
        exhaustEmptyHistory(engine)
        guard let observed = readContext(text, selection: CFRange(location: 0, length: 0)) else {
            fatalError("Expected field-start report")
        }
        let proof = CaretWordReport(word: observed.word, caretAtWordEnd: observed.caretAtWordEnd,
                                    selectionAnchoredAtCaret: observed.selectionAnchoredAtCaret,
                                    selectionLength: observed.selectionLength,
                                    elementSignature: observed.elementSignature,
                                    appBundleId: observed.appBundleId, expectedRevision: engine.typingRevision,
                                    caretAtFieldStart: observed.caretAtFieldStart, fieldIsEmpty: observed.fieldIsEmpty)
        check(engine.recoverCaretWord(proof, nativeBackspaceProof: true) == .validated,
              "actual empty field or field start validates native proof")
        check(!engine.cursorMovedSinceReset && !engine.focusChangedDuringTyping && !engine.needsBackspaceContextProof,
              "native boundary proof clears soft guards")
        engine.vRestoreAfterMarkCancel = 1
        engine.vCheckSpelling = 1
        engine.vRestoreIfWrongSpelling = 1
        var screen = ""
        for key in "diff" { press(key, engine: engine, screen: &screen) }
        check(screen == "dif", "mark cancellation produces dif before boundary")
        let result = engine.processWordBreak(character: " ")
        check(result.shouldConsume && result.newCharacters.map { $0.unicode(codeTable: .unicode) }.joined() == "diff ",
              "restoration after mark cancellation works following proof")
    }
}

func backspaceInstantCancellationScenario() {
    let settings = SharedSettings.shared
    let previous = settings.instantRestoreOnWrongSpelling
    defer { settings.instantRestoreOnWrongSpelling = previous }
    settings.instantRestoreOnWrongSpelling = true

    let engine = makeEngine()
    exhaustEmptyHistory(engine)
    guard let observed = readContext("", selection: CFRange(location: 0, length: 0)) else {
        fatalError("Expected empty field report")
    }
    let proof = CaretWordReport(word: observed.word, caretAtWordEnd: observed.caretAtWordEnd,
                                selectionAnchoredAtCaret: observed.selectionAnchoredAtCaret,
                                selectionLength: observed.selectionLength,
                                elementSignature: observed.elementSignature,
                                appBundleId: observed.appBundleId, expectedRevision: engine.typingRevision,
                                caretAtFieldStart: observed.caretAtFieldStart, fieldIsEmpty: observed.fieldIsEmpty)
    check(engine.recoverCaretWord(proof, nativeBackspaceProof: true) == .validated,
          "native empty-field proof validates before instant cancellation")
    engine.vRestoreAfterMarkCancel = 1
    engine.vCheckSpelling = 1
    engine.vRestoreIfWrongSpelling = 1
    var screen = ""
    for key in "dif" { press(key, engine: engine, screen: &screen) }
    check(screen == "dì", "first f applies the mark")
    let result = engine.processKey(character: "f", keyCode: VietnameseData.keyCode(for: "f")!, isUppercase: false)
    check(result.shouldConsume && result.backspaceCount == 2, "second f immediately replaces owned dì")
    screen = String(screen.dropLast(result.backspaceCount))
        + result.newCharacters.map { $0.unicode(codeTable: .unicode) }.joined()
    let raw = "diff".map { RawKeystroke(keyCode: VietnameseData.keyCode(for: $0)!) }
    check(screen == "diff" && engine.buffer.getKeystrokeSequence() == raw,
          "instant cancellation produces diff and preserves raw diff")
}

func backspaceUnownedScenarios() {
    let engine = makeEngine()
    exhaustEmptyHistory(engine)
    guard let stale = readContext("old ", selection: CFRange(location: 4, length: 0)) else {
        fatalError("Expected empty boundary after old text")
    }
    let staleReport = CaretWordReport(word: stale.word, caretAtWordEnd: stale.caretAtWordEnd,
                                      selectionAnchoredAtCaret: stale.selectionAnchoredAtCaret,
                                      selectionLength: stale.selectionLength, elementSignature: stale.elementSignature,
                                      appBundleId: stale.appBundleId, expectedRevision: engine.typingRevision,
                                      caretAtFieldStart: stale.caretAtFieldStart, fieldIsEmpty: stale.fieldIsEmpty)
    check(!staleReport.caretAtFieldStart && !staleReport.fieldIsEmpty, "old-space boundary is not field start or empty")
    check(engine.recoverCaretWord(staleReport, nativeBackspaceProof: true) != .validated,
          "native proof rejects stale old-space boundary")
    check(engine.needsBackspaceContextProof, "stale boundary leaves guards in place")
    check(engine.recoverCaretWord(report("old", engine), nativeBackspaceProof: true) == .rejected(.wordMismatch),
          "native proof never imports an old word")
    var screen = ""
    for key in "abc" { press(key, engine: engine, screen: &screen) }
    let partial = engine.recoverCaretWord(report("oldabc", engine), nativeBackspaceProof: true)
    check(partial == .rejected(.engineHasPartialWord),
          "native proof rejects an unowned prefix")
    let legacy = makeEngine()
    exhaustEmptyHistory(legacy)
    check(legacy.recoverCaretWord(report("", legacy)) == .validated,
          "default mouse and focus lane accepts the existing empty boundary")
}

func backspaceHardDesyncScenarios() {
    let engine = makeEngine()
    engine.bufferDesyncDetected = true
    _ = engine.processBackspace()
    check(engine.bufferDesyncDetected && !engine.needsBackspaceContextProof,
          "empty delete preserves hard desync and does not request proof")
    let empty = readContext("", selection: CFRange(location: 0, length: 0))!
    let proof = CaretWordReport(word: empty.word, caretAtWordEnd: true, selectionAnchoredAtCaret: true,
                                selectionLength: 0, elementSignature: "field", appBundleId: nil,
                                expectedRevision: engine.typingRevision, caretAtFieldStart: true, fieldIsEmpty: true)
    _ = engine.recoverCaretWord(proof, nativeBackspaceProof: true)
    check(engine.bufferDesyncDetected, "proof cannot clear hard desync")
    _ = engine.processWordBreak(character: " ")
    check(!engine.bufferDesyncDetected, "normal word boundary resets hard desync")

    let guarded = makeEngine()
    var screen = ""
    for key in "abc" { press(key, engine: guarded, screen: &screen) }
    _ = guarded.processWordBreak(character: " ")
    guarded.cursorMovedSinceReset = true
    guarded.bufferDesyncDetected = true
    _ = guarded.processBackspace()
    check(guarded.bufferDesyncDetected, "guarded history clear preserves hard desync")
}

func backspaceReaderMetadataScenarios() {
    for (text, location, atStart, empty, expectedTextReads) in [
        ("", 0, true, true, 0), (" old", 0, true, false, 1),
        ("old ", 4, false, false, 1), ("😀 ", 3, false, false, 1)
    ] {
        var selections = 0
        var lengths = 0
        var texts = 0
        let provider = CaretWordAXReader.Provider(
            role: { "AXTextField" }, subrole: { nil }, isEditable: { true },
            selection: { selections += 1; return CFRange(location: location, length: 0) },
            length: { lengths += 1; return text.utf16.count },
            text: { range in
                texts += 1
                return (text as NSString).substring(with: NSRange(location: range.location, length: range.length))
            }, isStillFocused: { true })
        let observed = CaretWordAXReader.read(provider, signature: "field", bundleId: nil, revision: 1)
        check(observed?.caretAtFieldStart == atStart && observed?.fieldIsEmpty == empty,
              "reader metadata reflects UTF-16 selection and field length")
        check(selections == 2 && lengths == 1 && texts == expectedTextReads,
              "reader metadata adds no selection, length or text reads")
    }
}

func backspaceGeometryRetryScenarios() {
    for token in ["caretNotAtWordEnd", "selectionChanged", "invalidSelection", "invalidBounds",
                  "textLengthMismatch", "nonCollapsedSelection"] {
        check(CaretWordAXReader.canRetryNativeGeometry(token + " location=1", retryCount: 0), "allowed geometry token")
        check(CaretWordAXReader.canRetryNativeGeometry(token, retryCount: 1), "second geometry retry allowed")
        check(!CaretWordAXReader.canRetryNativeGeometry(token, retryCount: 2), "third geometry retry forbidden")
        check(!CaretWordAXReader.canRetryNativeGeometry(token + "Extra", retryCount: 0), "token suffix rejected")
    }
    for token in ["textUnavailable", "selectionUnavailable", "secureField", "notEditable", "focusChanged", ""] {
        check(!CaretWordAXReader.canRetryNativeGeometry(token, retryCount: 0), "permanent failure not retried")
    }
    let engine = makeEngine()
    exhaustEmptyHistory(engine)
    var diagnostic = ""
    var reads = 0
    let stale = readContext("secret", selection: CFRange(location: 1, length: 0), role: "AXTextArea",
                            ranges: { _ in reads += 1 }, diagnostic: { diagnostic = $0 })
    check(stale == nil && diagnostic == "caretNotAtWordEnd location=1 selectionLength=0 fieldLength=6 rightLength=5 rightClass=letter",
          "midword diagnostic contains only numeric geometry and scalar class")
    check(reads == 2 && !diagnostic.contains("secret"), "diagnostic adds no text reads or raw content")
    check(readContext("abc", selection: CFRange(location: 1, length: 1), role: "AXTextArea") == nil,
          "native retry reader rejects selected text")
    check(readContext("abc", selection: CFRange(location: 3, length: 0), role: "AXTextArea",
                      subrole: "AXSecureTextField") == nil, "native retry reader rejects secure field")
    let empty = readContext("", selection: CFRange(location: 0, length: 0), role: "AXTextArea")!
    let proof = CaretWordReport(word: empty.word, caretAtWordEnd: empty.caretAtWordEnd,
                            selectionAnchoredAtCaret: empty.selectionAnchoredAtCaret, selectionLength: empty.selectionLength,
                            elementSignature: empty.elementSignature, appBundleId: empty.appBundleId,
                            expectedRevision: engine.typingRevision, caretAtFieldStart: true, fieldIsEmpty: true)
    check(engine.recoverCaretWord(proof, nativeBackspaceProof: true) == .validated, "fresh empty retry validates")
    let owned = makeEngine()
    exhaustEmptyHistory(owned)
    var screen = ""
    for key in "abc" { press(key, engine: owned, screen: &screen) }
    let raw = owned.buffer.getKeystrokeSequence()
    check(owned.recoverCaretWord(report(screen, owned), nativeBackspaceProof: true) == .validated &&
          owned.buffer.getKeystrokeSequence() == raw, "fresh owned retry validates without changing raw keys")
}

func trustedDeletionBoundaryScenarios() {
    let engine = makeEngine()
    exhaustEmptyHistory(engine)
    let emptyProof = CaretWordReport(word: "", caretAtWordEnd: true, selectionAnchoredAtCaret: true,
                                     selectionLength: 0, elementSignature: "field", appBundleId: nil,
                                     expectedRevision: engine.typingRevision, caretAtFieldStart: true, fieldIsEmpty: true)
    check(engine.recoverCaretWord(emptyProof, nativeBackspaceProof: true) == .validated,
          "trusted deletion starts at a proven empty boundary")
    engine.vRestoreIfWrongSpelling = 0
    var screen = ""
    for key in "ser" { press(key, engine: engine, screen: &screen) }
    check(screen == "sẻ", "transformed word has fewer visible characters than raw keys")
    for _ in 0..<screen.count {
        _ = engine.processBackspace()
        screen.removeLast()
    }
    check(engine.buffer.isEmpty && engine.history.count == 0 && !engine.cursorMovedSinceReset,
          "deleting exactly the owned word preserves trusted boundary")
    engine.vCheckSpelling = 1
    engine.vRestoreIfWrongSpelling = 1
    for key in "server" { press(key, engine: engine, screen: &screen) }
    let serverRaw = "server".map { RawKeystroke(keyCode: VietnameseData.keyCode(for: $0)!) }
    check(screen == "server" && engine.buffer.getKeystrokeSequence() == serverRaw,
          "early restored server retains owned raw keys")
    let restored = engine.processWordBreak(character: " ")
    check(screen == "server" && !restored.shouldConsume,
          "server restores before space after deleting exactly the owned word")

    let beyond = makeEngine()
    var owned = ""
    for key in "ser" { press(key, engine: beyond, screen: &owned) }
    for _ in 0..<owned.count { _ = beyond.processBackspace() }
    _ = beyond.processBackspace()
    check(beyond.cursorMovedSinceReset, "backspace beyond owned boundary becomes uncertain")
    beyond.vCheckSpelling = 1
    beyond.vRestoreIfWrongSpelling = 1
    owned = ""
    for key in "server" { press(key, engine: beyond, screen: &owned) }
    check(beyond.cursorMovedSinceReset, "new word after crossing boundary stays guarded")
    check(!beyond.processWordBreak(character: " ").shouldConsume, "guarded word is not restored")

    let unknown = makeEngine()
    unknown.resetWithCursorMoved()
    var unknownScreen = "prefixOLD"
    for _ in 0..<3 { _ = unknown.processBackspace(); unknownScreen.removeLast() }
    unknown.vCheckSpelling = 1
    unknown.vRestoreIfWrongSpelling = 1
    for key in "server" {
        let result = unknown.processKey(character: key, keyCode: VietnameseData.keyCode(for: key)!, isUppercase: false)
        if result.shouldConsume {
            check(result.backspaceCount <= unknownScreen.count - "prefix".count, "replacement stays within owned suffix")
            unknownScreen = String(unknownScreen.dropLast(result.backspaceCount)) +
                result.newCharacters.map { $0.unicode(codeTable: .unicode) }.joined()
        } else {
            unknownScreen.append(key)
        }
    }
    check(unknownScreen.hasPrefix("prefix") && String(unknownScreen.dropFirst("prefix".count)) == unknown.getCurrentWord(),
          "unknown prefix remains untouched while owned suffix is tracked")
    check(unknown.cursorMovedSinceReset, "unknown prefix remains guarded after deletes and typing")
    check(!unknown.processWordBreak(character: " ").shouldConsume, "unknown prefix word is not restored")
    var unknownWord = ""
    for key in "server" { press(key, engine: unknown, screen: &unknownWord) }
    check(unknownWord == "server" && unknown.buffer.getKeystrokeSequence() == serverRaw,
          "word after explicit space retains owned raw keys")
    let afterBoundary = unknown.processWordBreak(character: " ")
    check(unknownWord == "server" && !afterBoundary.shouldConsume,
          "explicit space permits subsequent early word restoration")

    for guardKind in 0..<3 {
        let guarded = makeEngine()
        var word = ""
        press("a", engine: guarded, screen: &word)
        if guardKind == 0 { guarded.focusChangedDuringTyping = true }
        if guardKind == 1 { guarded.bufferDesyncDetected = true }
        if guardKind == 2 { guarded.resetWithCursorMoved() }
        _ = guarded.processBackspace()
        check(guarded.cursorMovedSinceReset && (guardKind != 1 || guarded.bufferDesyncDetected),
              "focus, desync and navigation uncertainty survives deletion")
    }

    let historical = makeEngine()
    var previous = ""
    for key in "abc" { press(key, engine: historical, screen: &previous) }
    let previousRaw = historical.buffer.getKeystrokeSequence()
    _ = historical.processWordBreak(character: " ")
    var current = ""
    press("a", engine: historical, screen: &current)
    _ = historical.processBackspace()
    check(historical.buffer.isEmpty && historical.spaceCount == 1 && !historical.cursorMovedSinceReset,
          "deleting owned letter restores preceding space state")
    _ = historical.processBackspace()
    check(historical.spaceCount == 0 && historical.getCurrentWord() == previous &&
          historical.buffer.getKeystrokeSequence() == previousRaw,
          "deleting restored space recovers exact prior word and raw sequence")

    do {
        let settings = SharedSettings.shared
        let oldSetting = settings.instantRestoreOnWrongSpelling
        defer { settings.instantRestoreOnWrongSpelling = oldSetting }
        settings.instantRestoreOnWrongSpelling = true
        let instant = makeEngine()
        instant.vRestoreIfWrongSpelling = 0
        var instantScreen = ""
        for key in "ser" { press(key, engine: instant, screen: &instantScreen) }
        for _ in 0..<instantScreen.count { _ = instant.processBackspace() }
        instantScreen = ""
        instant.vRestoreAfterMarkCancel = 1
        instant.vCheckSpelling = 1
        instant.vRestoreIfWrongSpelling = 1
        for key in "dif" { press(key, engine: instant, screen: &instantScreen) }
        let result = instant.processKey(character: "f", keyCode: VietnameseData.keyCode(for: "f")!, isUppercase: false)
        check(result.shouldConsume && result.backspaceCount == 2 &&
              result.newCharacters.map { $0.unicode(codeTable: .unicode) }.joined() == "diff",
              "instant mark cancellation restores after trusted owned deletion")
    }

    let overflow = makeEngine()
    for _ in 0..<100 {
        _ = overflow.processKey(character: "a", keyCode: VietnameseData.keyCode(for: "a")!, isUppercase: false)
    }
    check(overflow.buffer.hasOverflow, "overflow fixture contains tracked overflow")
    _ = overflow.processBackspace()
    check(!overflow.buffer.isEmpty, "overflow deletion cannot shortcut to empty")
}

func runBackspaceContextScenarios() {
    trustedDeletionBoundaryScenarios()
    backspaceProducerScenarios()
    backspaceBoundaryScenarios()
    backspaceInstantCancellationScenario()
    backspaceUnownedScenarios()
    backspaceHardDesyncScenarios()
    backspaceReaderMetadataScenarios()
    backspaceGeometryRetryScenarios()
}
