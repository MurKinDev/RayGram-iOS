load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# The old Swiftgram settings screen («RayGram» under «Деньги») was removed on 2026-11-27: its rows
# live in the RayGram menu (RGSettingsMenu + the zone features). Only the asset catalog stays —
# its pictures («SaveToCloud», «RaygramContextMenu», the pay-wall art) are used by other modules.
filegroup(
    name = "RGUIAssets",
    srcs = glob(["Images.xcassets/**"]),
    visibility = ["//visibility:public"],
)
