load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "EliteTools",
    module_name = "EliteTools",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = [
        "//submodules/AccountContext",
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/ComponentFlow",
        "//submodules/EliteAutomation",
        "//submodules/ItemListUI",
        "//submodules/PresentationDataUtils",
        "//submodules/AvatarNode",
        "//submodules/LegacyMediaPickerUI",
        "//submodules/MapResourceToAvatarSizes",
        "//submodules/TelegramUI/Components/AvatarEditorScreen",
        "//submodules/TelegramUI/Components/Settings/WallpaperGalleryScreen",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/TelegramUI/Components/EntityKeyboard",
        "//submodules/TelegramCore",
        "//submodules/TelegramPresentationData",
        "//submodules/WallpaperBackgroundNode",
        "//submodules/SSignalKit/SwiftSignalKit",
    ],
    visibility = ["//visibility:public"],
)
