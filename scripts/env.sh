# Source this: selects the swift.org toolchain (needed for the Wasm build).
export TOOLCHAINS=$(plutil -extract CFBundleIdentifier raw ~/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/Info.plist)
export TANGIBILITY_WASM_SDK=swift-6.4.4-RELEASE_wasm
