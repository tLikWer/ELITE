import Foundation

private func presentationExpect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

func testEliteLocalPresentation() {
    let suite = "elite.presentation.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = EliteReadReceiptSettings(accountId: 100, defaults: defaults)
    let second = EliteReadReceiptSettings(accountId: 200, defaults: defaults)
    let original = "Anna Ivanova"
    presentationExpect(first.localDisplayTitle(peerId: 1, original: original) == original, "Missing override preserves original")
    var value = EliteLocalPresentationOverride()
    value.alias = "Sister"
    value.initials = "👩🏽‍💻"
    value.gradientAnimation = .preset("aurora")
    first.setLocalPresentationOverride(peerId: 1, value: value)
    presentationExpect(first.localDisplayTitle(peerId: 1, original: original) == "Sister", "Alias applies locally")
    presentationExpect(second.localDisplayTitle(peerId: 1, original: original) == original, "Same peer in another account is isolated")
    presentationExpect(first.localDisplayTitle(peerId: 2, original: original) == original, "Unselected peer preserves original")
    var global = EliteLocalPresentationOverride()
    global.deletedName = true
    global.ghost = true
    global.warningLabel = "scam"
    global.gradientAnimation = .init(mode: .rotate, colors: [1, 2, 3, 4])
    first.defaultPresentationMask = global
    presentationExpect(first.localDisplayTitle(peerId: 1, original: original) == "Deleted Account", "Global mask takes priority over alias")
    presentationExpect(second.presentationMask(peerId: 1).ghost == nil, "Global mask is isolated by account")
    var exception = value
    exception.deletedName = false
    exception.ghost = false
    exception.warningLabel = ""
    exception.preventSending = true
    first.setLocalPresentationOverride(peerId: 1, value: exception)
    presentationExpect(first.localDisplayTitle(peerId: 1, original: original) == "Sister", "An individual chat may opt out")
    presentationExpect(first.presentationMask(peerId: 1).warningLabel == "" && first.presentationMask(peerId: 2).warningLabel == "scam", "A label exception affects only one chat")
    let restoredMask = EliteReadReceiptSettings(accountId: 100, defaults: defaults)
    presentationExpect(restoredMask.presentationMask(peerId: 1).preventSending == true && restoredMask.presentationMask(peerId: 2).preventSending == nil, "Send blocking survives relaunch only for the chosen chat")
    var globalStyle = EliteAvatarStyle()
    globalStyle.enabled = true
    globalStyle.onlyMissingPhotos = true
    first.avatarStyle = globalStyle
    presentationExpect(first.avatarPresentationOverride(peerId: 2, hasPhoto: false)?.gradientAnimation?.colors == [1, 2, 3, 4], "All selected colors survive global fallback")
    presentationExpect(first.avatarPresentationOverride(peerId: 2, hasPhoto: true) == nil, "Real photo respects the global missing-photo filter")
    var lettering = EliteLocalPresentationOverride()
    lettering.avatarTextColor = 0x2399ee
    first.setLocalPresentationOverride(peerId: 2, value: lettering)
    presentationExpect(first.resolvedAvatarStyle(peerId: 2, hasPhoto: false)?.foreground == 0x2399ee, "Changing text color overrides only the letters")
    presentationExpect(first.avatarPresentationOverride(peerId: 2, hasPhoto: false)?.gradientAnimation == global.gradientAnimation, "Changing text color preserves inherited motion")
    first.defaultPresentationMask.gradientAnimation = .preset("aurora")
    presentationExpect(first.avatarPresentationOverride(peerId: 2, hasPhoto: false)?.gradientAnimation == .preset("aurora"), "Text color permits later global motion changes")
    first.setLocalPresentationOverride(peerId: 2, value: .init())
    presentationExpect(first.localPresentationOverride(peerId: 2) == nil && !first.localPresentationPeerIds.contains(2), "Clearing the last change removes its chat from the customized list")
    defaults.set(try! JSONEncoder().encode(EliteLocalPresentationOverride()), forKey: "elite.account.100.presentation.v1.3")
    presentationExpect(!first.localPresentationPeerIds.contains(3), "Empty records from previous versions do not appear in the customized list")
    first.avatarStyle = EliteAvatarStyle()
    first.defaultPresentationMask = EliteLocalPresentationOverride()
    first.setLocalPresentationOverride(peerId: 1, value: value)
    let persistentBeforeScope = defaults.dictionaryRepresentation()
    first.setChatHeaderGradient(peerId: 1, value: .preset("rainbow"))
    presentationExpect(first.avatarPresentationOverride(peerId: 1, hasPhoto: false, surface: .chatHeader)?.gradientAnimation == .preset("rainbow"), "Open header receives transient gradient")
    presentationExpect(first.avatarPresentationOverride(peerId: 1, hasPhoto: false)?.gradientAnimation == .preset("aurora"), "List/profile/default surface keeps persistent gradient")
    presentationExpect(first.avatarPresentationOverride(peerId: 1, hasPhoto: true, surface: .chatHeader)?.gradientAnimation == .preset("aurora"), "A real photo excludes transient header styling")
    presentationExpect(second.chatHeaderGradient(peerId: 1) == nil, "Transient appearance does not leak to another account")
    presentationExpect(NSDictionary(dictionary: defaults.dictionaryRepresentation()).isEqual(to: persistentBeforeScope), "Temporary header appearance never writes preferences")
    let scopeRelaunched = EliteReadReceiptSettings(accountId: 100, defaults: defaults)
    presentationExpect(scopeRelaunched.chatHeaderGradient(peerId: 1) == nil, "Header effects never survive restart")
    first.setChatHeaderGradient(peerId: 1, value: nil)
    presentationExpect(first.avatarPresentationOverride(peerId: 1, hasPhoto: false, surface: .chatHeader) == value, "Releasing a header effect restores the current persistent appearance")
    let relaunched = EliteReadReceiptSettings(accountId: 100, defaults: defaults)
    presentationExpect(relaunched.localPresentationOverride(peerId: 1) == value, "All fields survive restart")
    presentationExpect(relaunched.localPresentationPeerIds == [1], "Local list stays account scoped")
    presentationExpect(relaunched.resolvedAvatarStyle(peerId: 1, hasPhoto: false)?.customText == "👩🏽‍💻", "Initials preserve graphemes")
    presentationExpect(relaunched.resolvedAvatarStyle(peerId: 2, hasPhoto: false) == nil, "Existing disabled global avatar fallback remains off")
    presentationExpect(first.localPresentationOverride(peerId: 1)?.displayTitle(original: original, first: "Anna", last: "Ivanova") == "Sister", "No mutation of original names")
    value.alias = nil; value.firstName = "Anya"
    presentationExpect(value.displayTitle(original: original, first: "Anna", last: "Ivanova") == "Anya Ivanova", "Partial names inherit original surname")
    presentationExpect(value.displayTitle(original: original, first: "Anna", last: "Ivanova", lastNameFirst: true) == "Ivanova Anya", "Display ordering is preserved")
    value.firstName = ""; value.lastName = ""
    presentationExpect(value.displayTitle(original: original, first: "Anna", last: "Ivanova") == original, "Empty name cannot erase identity")
    var style = EliteAvatarStyle(); style.enabled = true; style.onlyMissingPhotos = true
    value.avatarStyle = style
    presentationExpect(value.resolvedAvatarStyle(fallback: EliteAvatarStyle(), peerId: 1, hasPhoto: true) == nil, "Per-peer missing-photo policy respects original photo")
    presentationExpect(value.resolvedAvatarStyle(fallback: EliteAvatarStyle(), peerId: 1, hasPhoto: false) != nil, "Empty avatars support per-peer gradients")
    var gradient = EliteAvatarGradientAnimation(colors: [], duration: .infinity, intensity: .nan)
    presentationExpect(gradient.resolvedDuration == 8 && gradient.resolvedIntensity == 0.65 && gradient.resolvedColors.count == 2, "Invalid animation values cannot exhaust the renderer")
    gradient.colors = [0xff123456]
    presentationExpect(gradient.resolvedColors == [0x123456, 0x123456], "Colors are valid RGB even after malformed imports")
    for mode in [EliteAvatarGradientAnimation.Mode.shift, .rotate, .aurora, .rainbow] {
        var animation = EliteAvatarGradientAnimation(mode: mode)
        let beginning = animation.axis(at: 0)
        let end = animation.axis(at: 1)
        presentationExpect(beginning == end, "Gradient geometry must join at the cycle boundary")
        let quarter = animation.axis(at: 0.25)
        presentationExpect(beginning != quarter, "Motion must move the gradient in space")
        for frame in 0...32 {
            let axis = animation.axis(at: Double(frame) / 32)
            let delta = axis.end - axis.start
            presentationExpect(delta.x * delta.x + delta.y * delta.y > 0.25, "A gradient must not collapse into one flat color mid-cycle")
        }
        animation.clockwise = false
        let reversed = animation.axis(at: 0.75)
        presentationExpect(abs(reversed.start.x - quarter.start.x) < 1e-12 && abs(reversed.end.y - quarter.end.y) < 1e-12, "Reverse direction follows the same trajectory backwards")
    }
    first.setLocalPresentationOverride(peerId: -200, value: value)
    second.setLocalPresentationOverride(peerId: 1, value: value)
    first.setLocalPresentationOverride(peerId: 1, value: nil)
    presentationExpect(first.localDisplayTitle(peerId: 1, original: original) == original, "Single reset restores original presentation")
    first.resetLocalPresentation()
    presentationExpect(first.localPresentationPeerIds.isEmpty && second.localPresentationPeerIds == [1], "Reset all only affects its account")
    defaults.set(Data("{\"version\":99}".utf8), forKey: "elite.account.100.presentation.v1.99")
    presentationExpect(first.localPresentationOverride(peerId: 99) == nil, "Unknown future schema is not interpreted")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("elite-local-photos-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let photos = EliteReadReceiptSettings(accountId: 300, defaults: defaults, localAvatarDirectory: directory)
    let otherPhotos = EliteReadReceiptSettings(accountId: 400, defaults: defaults, localAvatarDirectory: directory)
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5b8AAAAASUVORK5CYII=")!
    do {
        try photos.setLocalAvatarImage(peerId: 1, data: png)
        try otherPhotos.setLocalAvatarImage(peerId: 1, data: png)
        let imageId = photos.localPresentationOverride(peerId: 1)!.avatarImageId!
        let photoURL = photos.localAvatarURL(imageId: imageId)!
        presentationExpect((try? Data(contentsOf: photoURL)) == png, "Local photo is durable, not a temporary picker URL")
        let restored = EliteReadReceiptSettings(accountId: 300, defaults: defaults, localAvatarDirectory: directory)
        presentationExpect(restored.localPresentationOverride(peerId: 1)?.avatarImageId == imageId, "Photo reference survives account recreation")
        presentationExpect(photos.localAvatarURL(imageId: "../../profile") == nil, "Asset identity cannot traverse directories")
        presentationExpect(photos.localAvatarURL(imageId: imageId) != otherPhotos.localAvatarURL(imageId: imageId), "Photo directories are account isolated")
        photos.removeLocalAvatarImage(peerId: 1)
        presentationExpect(photos.localPresentationPeerIds.isEmpty, "Removing the only custom photo also removes the list entry")
        presentationExpect(!FileManager.default.fileExists(atPath: photoURL.path), "Photo reset cleans up its durable asset")
        presentationExpect(otherPhotos.localPresentationOverride(peerId: 1)?.avatarImageId != nil, "Reset never touches another account's photo")
        var snapshot = EliteProfileSnapshot(title: "Morning", about: "Visible bio", initials: "M", gifts: ["Rose"])
        snapshot.personalChannel = .init(peerId: 456, title: "Morning news", username: "morning", subscribers: 42, postPreview: "Breakfast")
        snapshot.personalChannel?.avatarThumbnail = png
        snapshot.personalChannel?.avatarInitials = "MN"
        snapshot.personalChannel?.postTimestamp = 1700000000
        snapshot.birthday = .init(day: 29, month: 2, year: nil)
        snapshot.businessAddress = "Tashkent"
        snapshot.businessLatitude = 41.311
        snapshot.businessLongitude = 69.279
        snapshot.phone = "998900000000"
        snapshot.businessHours = .init(timezone: "Asia/Tashkent", intervals: [480 ..< 1080, 1920 ..< 2520])
        snapshot.additionalUsernames = ["another_name"]
        snapshot.sourceTestingEnvironment = false
        snapshot.headerAppearance = .init(profileColor: 7, backgroundEmojiId: 123, encodedStatus: nil)
        let oldSnapshot = try JSONDecoder().decode(EliteProfileSnapshot.self, from: Data(#"{"title":"Old","username":"early","gifts":["Rose"]}"#.utf8))
        presentationExpect(oldSnapshot.personalChannel == nil && oldSnapshot.birthday == nil && oldSnapshot.headerAppearance == nil && oldSnapshot.gifts == ["Rose"], "Older saved copies decode without new detail fields")
        let underlying = otherPhotos.localAvatarImageId(peerId: 1)
        try photos.copyProfile(snapshot, avatarData: png)
        try otherPhotos.pasteProfile(peerId: 1)
        let appearanceId = otherPhotos.localAvatarImageId(peerId: 1)!
        presentationExpect(appearanceId != underlying, "Paste keeps the target's previous avatar")
        let appearanceURL = otherPhotos.localAvatarURL(imageId: appearanceId)!
        presentationExpect((try? Data(contentsOf: appearanceURL)) == png, "The pasted avatar is in the target account")
        try photos.copyProfile(EliteProfileSnapshot(title: "Another profile"), avatarData: nil)
        let reopened = EliteReadReceiptSettings(accountId: 400, defaults: defaults, localAvatarDirectory: directory)
        presentationExpect(reopened.pastedProfile(peerId: 1)?.gifts == ["Rose"], "Copies survive relaunch and clipboard replacement")
        let archived = reopened.pastedProfile(peerId: 1)
        presentationExpect(archived?.personalChannel == snapshot.personalChannel && archived?.birthday == snapshot.birthday, "The pinned channel, its preview, and a yearless birthday survive an account switch and relaunch")
        presentationExpect(archived?.businessAddress == snapshot.businessAddress && archived?.businessHours == snapshot.businessHours, "Business hours keep their timezone and weekly intervals")
        presentationExpect(archived?.businessLatitude == snapshot.businessLatitude && archived?.businessLongitude == snapshot.businessLongitude && archived?.phone == snapshot.phone, "Map and contact information survive relaunch")
        presentationExpect(archived?.additionalUsernames == snapshot.additionalUsernames && archived?.headerAppearance == snapshot.headerAppearance && archived?.sourceTestingEnvironment == false, "Additional handles, cover decoration, and environment survive clipboard replacement")
        presentationExpect(reopened.localDisplayTitle(peerId: 1, original: original) == "Morning", "Only the destination changes appearance")
        presentationExpect(photos.pastedProfile(peerId: 1) == nil, "Matching peer ids on other accounts are untouched")
        reopened.removePastedProfile(peerId: 1)
        presentationExpect(reopened.localAvatarImageId(peerId: 1) == underlying && !FileManager.default.fileExists(atPath: appearanceURL.path), "Restore removes only the copied image")
        try reopened.pasteProfile(peerId: 1)
        presentationExpect(reopened.localAvatarImageId(peerId: 1) == nil, "An empty source avatar hides the target photo")
        do { try photos.setLocalAvatarImage(peerId: 2, data: Data("not an image".utf8)); fatalError("Must reject arbitrary file data") } catch EliteLocalAvatarError.invalidImage {} catch { fatalError("Unexpected image validation error") }
    } catch { fatalError("Photo persistence failed: \(error)") }
    print("PASS local presentation inheritance, persistence, resets, account isolation and animation normalization")
}
