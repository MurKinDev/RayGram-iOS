load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# SQLCipher-backed storage of one Ray account: profiles (without secrets), sessions, messages,
# turns and tool-call accounting. The key lives in the Keychain; the database file is the account's.
swift_library(
    name = "RayStorage",
    module_name = "RayStorage",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayMemory:RayMemory",
        "//Raygram/RayKit/RaySkills:RaySkills",
        "//Raygram/RayKit/RaySubagents:RaySubagents",
        "//Raygram/RayKit/RayAutonomy:RayAutonomy",
        "//submodules/sqlcipher:sqlcipher",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host tests: SQLCipher and the repository rules, with an explicit key (the keychain is not used).
swift_test(
    name = "RayStorageTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayMemory:RayMemory",
        "//Raygram/RayKit/RaySkills:RaySkills",
        "//Raygram/RayKit/RaySubagents:RaySubagents",
        "//Raygram/RayKit/RayAutonomy:RayAutonomy",
        "//submodules/sqlcipher:sqlcipher",
    ],
)
