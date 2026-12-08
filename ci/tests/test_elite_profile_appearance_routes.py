"""Boundaries between the local appearance, profile menus and live account navigation."""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2] / "submodules"
PROFILE = ROOT / "TelegramUI/Components/PeerInfo"


class ProfileAppearanceRoutingTests(unittest.TestCase):
    def test_native_profile_routes_share_the_same_clipboard_menu(self):
        for screen in ["PeerInfoScreen/Sources/PeerInfoScreenPerformButtonAction.swift",
                       "ProfileScreen/Sources/ProfileScreen.swift"]:
            self.assertIn("EliteProfileAppearanceMenu.items(", (PROFILE / screen).read_text(encoding="utf-8"))
        presenter = (PROFILE / "ProfileScreen/Sources/ProfileScreenComponent.swift").read_text(encoding="utf-8")
        self.assertIn("kind == .more ? controller.eliteProfileMenuItems()", presenter)

    def test_live_content_requires_a_matching_signed_in_account(self):
        source = (ROOT / "TelegramUI/Sources/SharedAccountContext.swift").read_text(encoding="utf-8")
        navigation = source.split("public func openProfileFromSnapshot(", 1)[1].split("public func ", 1)[0]
        self.assertIn("$0.0.int64 == accountRecordId", navigation)
        self.assertIn("$0.1.account.peerId.toInt64() == accountPeerId", navigation)
        delegate = (ROOT / "TelegramUI/Sources/AppDelegate.swift").read_text(encoding="utf-8")
        opening = delegate.split("func openProfileFromSnapshot(", 1)[1].split("private func ", 1)[0]
        self.assertLess(opening.index("switchToAccount("), opening.index("context.engine.data.get("))
        self.assertGreater(opening.index("guard self.contextValue === session"), opening.index("await context.sharedContext.makePeerInfoController"))

    def test_copy_reads_the_large_completed_photo_or_preserves_the_gradient(self):
        avatar = (ROOT / "AvatarNode/Sources/PeerAvatar.swift").read_text(encoding="utf-8")
        capture = avatar.split("func fullPeerAvatarPhotoData(", 1)[1].split("public func ", 1)[0]
        self.assertIn("peer.largeProfileImage ?? peer.smallProfileImage", capture)
        self.assertIn("case .complete = kind", capture)
        menu = (PROFILE / "PeerInfoCommon/Sources/EliteProfileAppearanceMenu.swift").read_text(encoding="utf-8")
        self.assertIn("if usesAnimatedStyle {\n                imageBytes = .single(nil)", menu)
        self.assertNotIn("storyItem.text", menu)
