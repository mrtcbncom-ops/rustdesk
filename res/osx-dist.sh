#!/usr/bin/env bash

echo $MACOS_CODESIGN_IDENTITY
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
cd flutter; flutter pub get; cd -
~/.cargo/bin/flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h
./build.py --flutter
rm "Metsim Destek-$VERSION.dmg"
# security find-identity -v
codesign --force --options runtime -s $MACOS_CODESIGN_IDENTITY --deep --strict "./flutter/build/macos/Build/Products/Release/Metsim Destek.app" -vvv
create-dmg --volname "Metsim Destek Installer" --icon "Metsim Destek.app" 200 190 --hide-extension "Metsim Destek.app" --window-size 800 400 --app-drop-link 600 185 "Metsim Destek-$VERSION.dmg" "./flutter/build/macos/Build/Products/Release/Metsim Destek.app"
codesign --force --options runtime -s $MACOS_CODESIGN_IDENTITY --deep --strict "Metsim Destek-$VERSION.dmg" -vvv
# notarize the Metsim Destek-${{ env.VERSION }}.dmg
rcodesign notary-submit --api-key-path ~/.p12/api-key.json  --staple "Metsim Destek-$VERSION.dmg"
