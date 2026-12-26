load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Ray web tools: web_search and web_extract. Network access goes through the app transport
# policy (SOCKS5 proxy / direct-only rules), DNS/SSRF safety, a short-lived result cache and the
# same provider cascade as Ray-v3. No Telegram, no UI.
swift_library(
    name = "RayWeb",
    module_name = "RayWeb",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "RayWebTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
)
