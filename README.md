# RayGram for iOS

RayGram 13.5 is an unofficial Telegram client based on Swiftgram and Telegram for iOS. It adds chat appearance controls, customizable tabs and message actions, and extra profile information.

## Build a release IPA on macOS

Use Xcode and Bazel versions from [versions.json](versions.json). Install Git and Python 3, then run these commands from the repository root after cloning.

```sh
git submodule update --init --recursive
cp build-system/appstore-configuration.example.json build-system/appstore-configuration.json
```

Obtain your own [Telegram API credentials](https://my.telegram.org/apps). Set `api_id` and `api_hash` in the local copy. Keep the example files free of credentials.

The included self-signed certificate and profiles are for packaging only. The import script recreates `temp.keychain`, deleting any existing keychain with that name. Run it in a dedicated build account.

```sh
python3 build-system/Make/ImportCertificates.py --path build-system/fake-codesigning/certs
python3 -u build-system/Make/Make.py \
  --cacheDir="$HOME/telegram-bazel-cache" \
  build \
  --configurationPath=build-system/appstore-configuration.json \
  --codesigningInformationPath=build-system/fake-codesigning \
  --configuration=release_arm64 \
  --buildNumber=135007
```

The output is `bazel-bin/Telegram/Raygram.ipa`. Sign it with your own certificate and matching provisioning profiles before installing on a device.

The build script applies the [camera mask patch](build-system/RGPatches/tgcalls-call-camera-masks.patch) to tgcalls.

## Credits

Thanks to the Telegram iOS and Swiftgram contributors. Third-party components retain their respective copyright notices and licenses.
