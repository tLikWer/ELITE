"""Cross-module export contracts; real Photos authorization and writes require iOS."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "submodules/SaveToCameraRoll/Sources/SaveToCameraRoll.swift").read_text(encoding="utf-8")


class CameraRollExportTests(unittest.TestCase):
    def test_public_progress_api_wraps_the_checked_export(self):
        compat = SOURCE.split("public func saveToCameraRoll(", 1)[1].split("private extension", 1)[0]
        self.assertIn("-> Signal<Float, NoError>", compat)
        self.assertIn("return saveToCameraRollChecked(", compat)
        self.assertNotIn("performChanges", compat)

    def test_exports_read_content_and_keep_movie_lease_through_photos_completion(self):
        save = SOURCE.split("private func saveDownloadedMedia", 1)[1].split("public func copyToPasteboard", 1)[0]
        self.assertIn("resource.read()", save)
        self.assertIn("pairedVideo.lease(", save)
        self.assertIn("commit(cleanup: { lease.release() })", save)
        self.assertNotIn("FileManager.default.copyItem", save)
        self.assertNotIn("resource.path", save)
        self.assertNotIn("storagePath", save)
        self.assertIn("request.addResource(with: .pairedVideo", save)
        self.assertIn("guard success else", save)

    def test_download_progress_and_authorization_are_not_save_success(self):
        self.assertIn("subscriber.putError(.permissionDenied)", SOURCE)
        self.assertIn("subscriber.putError(.unavailable)", SOURCE)
        self.assertIn("min(0.99, progress)", SOURCE)
        self.assertIn("if success {\n                    subscriber.putNext(1.0)", SOURCE)
        self.assertEqual(SOURCE.count("PHPhotoLibrary.shared().performChanges"), 1)
        self.assertIn("SignalTakeAction(passthrough: true, complete: ready)", SOURCE)

    def test_save_does_not_require_read_access_to_other_photos(self):
        device = (ROOT / "submodules/DeviceAccess/Sources/DeviceAccess.swift").read_text(encoding="utf-8")
        branch = device.split("if case .save = mediaLibrarySubject", 1)[1].split("} else if let value = cachedMediaLibraryAccessStatus", 1)[0]
        self.assertIn("PHPhotoLibrary.authorizationStatus(for: .addOnly)", branch)
        self.assertIn("PHPhotoLibrary.requestAuthorization(for: .addOnly)", branch)
        self.assertNotIn("cachedMediaLibraryAccessStatus", branch)
