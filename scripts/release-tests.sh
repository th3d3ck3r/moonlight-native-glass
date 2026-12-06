# Release tests, run by the MoonlightLG Release Builder after it builds the app.
# Kept in the repository so new tests run without changing the builder.
# The builder sources this file with these variables set:
#   APP (built .app), VERSION, NUMERIC (version without channel), BUILD_NUMBER,
#   T (scratch folder for test binaries), PY (python3), LIBS (libs/mac).
# Each TEST_NAMES entry pairs with the TEST_CMDS entry at the same position;
# commands run from the repository root.

TEST_NAMES=(
    "App bundle structure and signature"
    "Version is $VERSION (build $BUILD_NUMBER)"
    "Engine message protocol"
    "Library/engine connection and recovery"
    "Stream statistics"
    "Touch Bar history"
    "Touch Bar telemetry"
    "Settings number fields"
    "Legal notices packaging"
    "Recorder core"
    "Recording plugin writes and plays real movies"
)
TEST_CMDS=(
    "'$PY' tests/native/check_bundle.py '$APP' arm64 && codesign --verify --deep --strict '$APP'"
    "/usr/libexec/PlistBuddy -c 'Print :MoonlightLGVersion' '$APP/Contents/Info.plist' | grep -qx '$NUMERIC'"
    "xcrun swiftc -swift-version 5 -parse-as-library macos-native/Sources/EngineProtocol.swift tests/native/EngineProtocolTests.swift -o '$T/engine-protocol-tests' && '$T/engine-protocol-tests'"
    "xcrun swiftc -swift-version 5 -parse-as-library macos-native/Sources/EngineProtocol.swift macos-native/Sources/EngineStore.swift tests/native/EngineStoreTests.swift -o '$T/engine-store-tests' && '$T/engine-store-tests'"
    "xcrun clang++ -std=c++17 tests/native/StreamStatsTests.cpp -o '$T/stream-stats-tests' && '$T/stream-stats-tests'"
    "xcrun clang++ -std=c++17 tests/native/TouchBarHistoryTests.cpp -o '$T/touchbar-history-tests' && '$T/touchbar-history-tests'"
    "'$PY' tests/native/TouchBarTelemetryTests.py"
    "'$PY' tests/native/NumericPreferenceEditorTests.py"
    "'$PY' tests/native/LegalNoticesTests.py"
    "xcrun clang++ -std=c++17 -pthread tests/native/RecorderCoreTests.cpp -o '$T/recorder-core-tests' && '$T/recorder-core-tests'"
    "'$PY' scripts/build-recorder-plugin.py '$T/libMoonlightLGRecorder.dylib' arm64 && xcrun clang++ -std=c++17 -fobjc-arc -I '$LIBS/include' tests/native/RecorderTests.mm -L '$LIBS/lib' -lopus.0 -framework Foundation -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework AudioToolbox -Wl,-rpath,'$LIBS/lib' -o '$T/recorder-tests' && DYLD_LIBRARY_PATH='$LIBS/lib' '$T/recorder-tests' '$T/libMoonlightLGRecorder.dylib' '$T/recording-fixtures'"
)
