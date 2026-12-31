cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

add_executable(${BINARY_NAME} WIN32
  "animation_export.cpp"
  "app_fonts.cpp"
  "auxiliary_window.cpp"
  "bubble_layout.cpp"
  "capture_controller.cpp"
  "capture_effects.cpp"
  "capture_run.cpp"
  "capture_target.cpp"
  "clipboard.cpp"
  "credentials.cpp"
  "document_flow.cpp"
  "document_page.cpp"
  "document_render.cpp"
  "document_window.cpp"
  "file_dialogs.cpp"
  "flutter_window.cpp"
  "global_hotkeys.cpp"
  "image_commands.cpp"
  "image_io.cpp"
  "image_pixels.cpp"
  "input_bubble.cpp"
  "json_codec.cpp"
  "key_names.cpp"
  "language_detection.cpp"
  "layer_canvas.cpp"
  "live_frames.cpp"
  "live_overlay.cpp"
  "main.cpp"
  "main_thread.cpp"
  "mcp_peer.cpp"
  "mcp_pipe.cpp"
  "mcp_rpc.cpp"
  "mcp_session.cpp"
  "mcp_desktop.cpp"
  "mcp_accessibility.cpp"
  "mcp_input.cpp"
  "mcp_foreground.cpp"
  "mcp_apps.cpp"
  "mcp_approval.cpp"
  "mcp_host.cpp"
  "mcp_preview.cpp"
  "mcp_preview_layout.cpp"
  "mcp_preview_paint.cpp"
  "uninstall_data.cpp"
  "media_frames.cpp"
  "message_window.cpp"
  "meeting_audio.cpp"
  "ocr.cpp"
  "ocr_layout.cpp"
  "overlay_morph.cpp"
  "overlay_window.cpp"
  "pin_windows.cpp"
  "platform_bridge.cpp"
  "preferences_store.cpp"
  "screen_capture.cpp"
  "screenshot_controller.cpp"
  "scroll_capture.cpp"
  "scroll_image.cpp"
  "selection_capture.cpp"
  "selection_context.cpp"
  "selection_monitor.cpp"
  "selection_watcher.cpp"
  "shortcut_rules.cpp"
  "speech_service.cpp"
  "synthetic_input.cpp"
  "text_encoding.cpp"
  "text_file.cpp"
  "tray_icon.cpp"
  "uia_selection.cpp"
  "utils.cpp"
  "video_io.cpp"
  "video_player.cpp"
  "voice_capture.cpp"
  "voice_controller.cpp"
  "voice_recognition.cpp"
  "voice_windows.cpp"
  "web_link.cpp"
  "win32_window.cpp"
  "windows_system.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})

target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")
target_compile_options(${BINARY_NAME} PRIVATE /utf-8 $<$<CXX_COMPILER_ID:MSVC>:/MP>)
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_20)

target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "d3d11.lib" "comctl32.lib" "gdi32.lib" "shell32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "d2d1.lib" "dwrite.lib" "oleacc.lib" "uxtheme.lib" "shlwapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "crypt32.lib" "advapi32.lib" "elscore.lib" "version.lib" "windowsapp.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "mf.lib" "mfplat.lib" "mfreadwrite.lib" "mfuuid.lib" "windowscodecs.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
set(SHERPA_ONNX_ROOT "${CMAKE_SOURCE_DIR}/../build/sherpa-onnx" CACHE PATH "sherpa-onnx Windows x64 shared library")
target_compile_definitions(${BINARY_NAME} PRIVATE SHERPA_ONNX_BUILD_SHARED_LIBS=1)
target_include_directories(${BINARY_NAME} PRIVATE "${SHERPA_ONNX_ROOT}/include")
target_link_libraries(${BINARY_NAME} PRIVATE "${SHERPA_ONNX_ROOT}/lib/sherpa-onnx-c-api.lib")

add_dependencies(${BINARY_NAME} flutter_assemble)

add_executable(transnap-mcp "mcp_main.cpp" "mcp_peer.cpp" "mcp_pipe.cpp" "mcp_rpc.cpp" "json_codec.cpp" "text_encoding.cpp")
apply_standard_settings(transnap-mcp)
target_compile_definitions(transnap-mcp PRIVATE NOMINMAX "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_features(transnap-mcp PRIVATE cxx_std_20)
target_compile_options(transnap-mcp PRIVATE /utf-8 $<$<CXX_COMPILER_ID:MSVC>:/MP>)
target_include_directories(transnap-mcp PRIVATE "${FLUTTER_MANAGED_DIR}/ephemeral/cpp_client_wrapper/include")
target_link_libraries(transnap-mcp PRIVATE "advapi32.lib" "windowsapp.lib")
add_dependencies(transnap-mcp flutter_assemble)
add_dependencies(${BINARY_NAME} transnap-mcp)
