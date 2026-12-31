cmake_minimum_required(VERSION 3.14)
project(transnap_native_tests LANGUAGES CXX)
cmake_policy(VERSION 3.14...3.25)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)

include(FetchContent)
FetchContent_Declare(
  googletest
  URL https://github.com/google/googletest/archive/refs/tags/v1.17.0.zip
)
FetchContent_MakeAvailable(googletest)

set(RUNNER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../runner")
set(WRAPPER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../flutter/ephemeral/cpp_client_wrapper/include")

add_executable(native_tests
  "bubble_layout_test.cpp"
  "document_flow_test.cpp"
  "document_page_test.cpp"
  "document_render_test.cpp"
  "json_codec_test.cpp"
  "image_pixels_test.cpp"
  "key_names_test.cpp"
  "language_detection_test.cpp"
  "live_frames_test.cpp"
  "main_thread_test.cpp"
  "mcp_foreground_cleanup_test.cpp"
  "mcp_peer_test.cpp"
  "mcp_rpc_test.cpp"
  "mcp_session_test.cpp"
  "mcp_preview_layout_test.cpp"
  "uninstall_data_test.cpp"
  "media_frames_test.cpp"
  "media_io_test.cpp"
  "ocr_layout_test.cpp"
  "overlay_morph_test.cpp"
  "preferences_store_test.cpp"
  "scroll_image_test.cpp"
  "selection_context_test.cpp"
  "shortcut_rules_test.cpp"
  "text_encoding_test.cpp"
  "text_file_test.cpp"
  "web_link_test.cpp"
  "${RUNNER_DIR}/bubble_layout.cpp"
  "${RUNNER_DIR}/document_flow.cpp"
  "${RUNNER_DIR}/document_page.cpp"
  "${RUNNER_DIR}/document_render.cpp"
  "${RUNNER_DIR}/json_codec.cpp"
  "${RUNNER_DIR}/image_pixels.cpp"
  "${RUNNER_DIR}/key_names.cpp"
  "${RUNNER_DIR}/language_detection.cpp"
  "${RUNNER_DIR}/live_frames.cpp"
  "${RUNNER_DIR}/main_thread.cpp"
  "${RUNNER_DIR}/mcp_peer.cpp"
  "${RUNNER_DIR}/mcp_rpc.cpp"
  "${RUNNER_DIR}/mcp_session.cpp"
  "${RUNNER_DIR}/mcp_preview_layout.cpp"
  "${RUNNER_DIR}/uninstall_data.cpp"
  "${RUNNER_DIR}/media_frames.cpp"
  "${RUNNER_DIR}/meeting_audio.cpp"
  "${RUNNER_DIR}/video_io.cpp"
  "${RUNNER_DIR}/animation_export.cpp"
  "${RUNNER_DIR}/image_io.cpp"
  "${RUNNER_DIR}/ocr_layout.cpp"
  "${RUNNER_DIR}/overlay_morph.cpp"
  "${RUNNER_DIR}/preferences_store.cpp"
  "${RUNNER_DIR}/scroll_image.cpp"
  "${RUNNER_DIR}/selection_context.cpp"
  "${RUNNER_DIR}/shortcut_rules.cpp"
  "${RUNNER_DIR}/text_encoding.cpp"
  "${RUNNER_DIR}/text_file.cpp"
  "${RUNNER_DIR}/web_link.cpp"
)
target_include_directories(native_tests PRIVATE "${RUNNER_DIR}" "${WRAPPER_DIR}")
target_compile_definitions(native_tests PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_features(native_tests PRIVATE cxx_std_20)
target_compile_options(native_tests PRIVATE /W4 /WX /utf-8 $<$<CXX_COMPILER_ID:MSVC>:/MP>)
target_link_libraries(native_tests PRIVATE GTest::gtest_main elscore.lib windowsapp.lib windowscodecs.lib
  d2d1.lib d3d11.lib dwrite.lib shlwapi.lib
  mf.lib mfplat.lib mfreadwrite.lib mfuuid.lib)

enable_testing()
include(GoogleTest)
gtest_discover_tests(native_tests)
