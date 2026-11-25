load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "EliteAutomation",
    module_name = "EliteAutomation",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    visibility = ["//visibility:public"],
)

swift_test(
    name = "EliteAutomationTests",
    srcs = glob(["Tests/**/*.swift"]),
    deps = [":EliteAutomation"],
)
