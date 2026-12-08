"""Boundaries between the local appearance, profile menus and live account navigation."""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2] / "submodules"
PROFILE = ROOT / "TelegramUI/Components/PeerInfo"


class ProfileAppearanceRoutingTests(unittest.TestCase):
    def test_archived_channel_uses_a_local_card_in_both_profiles(self):
        legacy = (PROFILE / "PeerInfoScreen/Sources/PeerInfoProfileItems.swift").read_text(encoding="utf-8")
        self.assertIn("items[.personalChannel]?.append(PeerInfoScreenArchivedChannelItem(channel: archived))", legacy)
        modern = (PROFILE / "ProfileScreen/Sources/ProfilePersonalChannelCardView.swift").read_text(encoding="utf-8")
        archived = modern.split("func measure(archived:", 1)[1].split("func measure(content:", 1)[0]
        self.assertIn("EliteArchivedChannelRow(frame:", archived)
        self.assertIn("self.cardView.isUserInteractionEnabled = false", archived)
        self.assertIn("self.accessibilityTraits = .staticText", archived)
        row = (PROFILE / "PeerInfoCommon/Sources/EliteArchivedChannelRow.swift").read_text(encoding="utf-8")
        self.assertIn("channel.avatarThumbnail", row)
        self.assertIn("channel.postTimestamp", row)
        self.assertNotIn("context.engine", row)
        self.assertNotIn("accessHash", row)

    def test_native_profile_routes_share_the_same_clipboard_menu(self):
        for screen in ["PeerInfoScreen/Sources/PeerInfoScreenPerformButtonAction.swift",
                       "ProfileScreen/Sources/ProfileScreen.swift"]:
            self.assertIn("EliteProfileAppearanceMenu.items(", (PROFILE / screen).read_text(encoding="utf-8"))
        presenter = (PROFILE / "ProfileScreen/Sources/ProfileScreenComponent.swift").read_text(encoding="utf-8")
        self.assertIn("kind == .more ? controller.eliteProfileMenuItems()", presenter)

    def test_paste_does_not_navigate_away_or_switch_accounts(self):
        menu = (PROFILE / "PeerInfoCommon/Sources/EliteProfileAppearanceMenu.swift").read_text(encoding="utf-8")
        self.assertNotIn("openProfileFromSnapshot", menu)
        self.assertNotIn("switchToAccount", menu)
        self.assertIn("settings.removePastedProfile(peerId: peerId)", menu)

    def test_presence_and_wallet_do_not_inherit_the_paste_destination(self):
        data = (PROFILE / "PeerInfoData/Sources/PeerInfoData.swift").read_text(encoding="utf-8")
        self.assertIn("status: content.status,", data)
        self.assertIn("peerInfoUserStatus(context: context, userPeerId: sourceId", data)
        clock = data.split("private func peerInfoUserStatus(", 1)[1].split("private func eliteLiveProfileContent(", 1)[0]
        self.assertIn("state.clock = PeerPresenceStatusManager(update: refresh)", clock)
        self.assertIn("state.clock?.reset(presence:", clock)
        for path in ("PeerInfoScreen/Sources/PeerInfoScreen.swift",
                     "ProfileScreen/Sources/Actions/ProfileHeaderTapHandler.swift"):
            screen = (PROFILE / path).read_text(encoding="utf-8")
            wallet = screen.split("if data.hasEliteProfileProjection {" if "PeerInfoScreen/" in path else "if let data = environment.data, data.hasEliteProfileProjection {", 1)[1]
            wallet = wallet.split("let screen = PeerWalletScreen", 1)[1].split("return", 1)[0]
            self.assertIn("profileContentCachedData", screen)
            self.assertNotIn("sendMoney:", wallet)
        wallet = (ROOT / "TelegramUI/Components/Wallet/PeerWalletScreen/Sources/PeerWalletScreen.swift").read_text(encoding="utf-8")
        self.assertIn("guard let sendMoney = component.sendMoney else {", wallet)

    def test_both_avatar_story_entry_points_follow_the_owner_of_the_ring(self):
        legacy = (PROFILE / "PeerInfoScreen/Sources/PeerInfoScreenOpenStories.swift").read_text(encoding="utf-8")
        self.assertIn("storyPeerId = self.avatarStoryPeerId", legacy)
        self.assertIn("peerId: storyPeerId", legacy)
        self.assertIn("focusedPeerId: storyPeerId", legacy)
        page_core = PROFILE / "ProfileScreen/Sources/PageCore"
        for source in ("ProfilePageCore+Avatar.swift", "ProfilePageCore.swift"):
            code = (page_core / source).read_text(encoding="utf-8")
            self.assertIn("peerId = self.storyPeerId", code)
            self.assertIn("avatarActions?.openStories(peerId: peerId", code)

    def test_copy_reads_the_large_completed_photo_or_preserves_the_gradient(self):
        avatar = (ROOT / "AvatarNode/Sources/PeerAvatar.swift").read_text(encoding="utf-8")
        capture = avatar.split("func fullPeerAvatarPhotoData(", 1)[1].split("public func ", 1)[0]
        self.assertIn("peer.largeProfileImage ?? peer.smallProfileImage", capture)
        self.assertIn("case .complete = kind", capture)
        menu = (PROFILE / "PeerInfoCommon/Sources/EliteProfileAppearanceMenu.swift").read_text(encoding="utf-8")
        self.assertIn("if usesAnimatedStyle {\n                imageBytes = .single(nil)", menu)
        self.assertNotIn("storyItem.text", menu)

    def test_pasted_collections_bind_to_the_visible_owner_and_keep_chat_actions_on_destination(self):
        data = (PROFILE / "PeerInfoData/Sources/PeerInfoData.swift").read_text(encoding="utf-8")
        projected = data.split("fileprivate func displaying(", 1)[1].split("return result", 1)[0]
        for field in ("peer", "chatPeer", "cachedData", "peerNotificationSettings", "encryptionKeyFingerprint"):
            self.assertIn(f"{field}: self.{field},", projected)
        for field in ("stories", "gifts", "collections", "music", "channel"):
            self.assertIn(f": content.{field},", projected)
        resolver = data.split("private func eliteLiveProfileContent(", 1)[1].split("private func elitePresentingProfile(", 1)[0]
        self.assertIn("snapshot.sourceTestingEnvironment", resolver)
        self.assertIn("peer?.id == sourceId", resolver)
        self.assertNotIn("switchToAccount", resolver)
        panes = (PROFILE / "PeerInfoPanes/Sources/PeerInfoPaneContainerNode.swift").read_text(encoding="utf-8")
        self.assertIn("scope: PeerInfoStoryPaneNode.Scope = .peer(id: data.eliteProfileSource?.id ?? peerId", panes)
        self.assertIn("peerId: data.eliteProfileSource?.id ?? data.peer?.id ?? peerId", panes)
        self.assertIn("isDisplayOnly: data.hasEliteProfileProjection", panes)
        self.assertIn("if changedContentOwner {", panes)
        self.assertIn("self.currentPanes.removeValue(forKey: key)?.removeFromContainer()", panes)

    def test_pasted_avatar_gallery_uses_the_live_album_or_only_the_local_file(self):
        album = (ROOT / "PeerInfoAvatarListNode/Sources/PeerInfoAvatarListNode.swift").read_text(encoding="utf-8")
        self.assertIn("self.albumPeerId != peer?.id", album)
        self.assertIn("usesStoredAvatarOnly ? self.storedAvatarEntries(", album)
        self.assertIn("LocalFileReferenceMediaResource(localFilePath: url.path", album)
        gallery = (ROOT / "PeerAvatarGalleryUI/Sources/AvatarGalleryController.swift").read_text(encoding="utf-8")
        self.assertIn("delete: !self.isDisplayOnly && self.canDelete", gallery)
        self.assertIn("setMain: self.isDisplayOnly ? nil", gallery)
        self.assertIn("edit: self.isDisplayOnly ? nil", gallery)
        for path in ["ProfileScreen/Sources/ProfileAvatarActions.swift", "PeerInfoScreen/Sources/PeerInfoScreen.swift"]:
            screen = (PROFILE / path).read_text(encoding="utf-8")
            self.assertIn("isDisplayOnly: isDisplayOnly", screen)
            self.assertIn("entries.allSatisfy(", screen)
