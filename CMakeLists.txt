cmake_minimum_required(VERSION 3.14)
project(EvmSignerUiPlugin LANGUAGES CXX)

if(DEFINED ENV{LOGOS_MODULE_BUILDER_ROOT})
    include($ENV{LOGOS_MODULE_BUILDER_ROOT}/cmake/LogosModule.cmake)
else()
    message(FATAL_ERROR "LogosModule.cmake not found. Set LOGOS_MODULE_BUILDER_ROOT.")
endif()

# SOURCES must be listed explicitly — the macro does not glob.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/metadata.json" METADATA_JSON)
string(JSON MODULE_NAME GET ${METADATA_JSON} name)

logos_module(
    NAME ${MODULE_NAME}
    REP_FILE src/evm_signer_ui.rep
    SOURCES
        src/evm_signer_ui_backend.h
        src/evm_signer_ui_backend.cpp
        src/intent_answer.h
        src/sheet_lines.h
        src/sheet_lines.cpp
    # Offline calldata decoding. A static archive, so it is linked in and no
    # library file lands beside the plugin for ui-host to mistake for one.
    EXTERNAL_LIBS
        logos_tx_decoder
    INCLUDE_DIRS
        src
)
