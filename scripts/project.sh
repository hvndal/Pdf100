#!/bin/bash
# Regenerates PDF100.xcodeproj from project.yml. Run after adding or removing files.
cd "$(dirname "$0")/.." && USER=${USER:-dev} "${XCODEGEN:-$( [ -x /opt/src/xcodegen/.build/release/xcodegen ] && echo /opt/src/xcodegen/.build/release/xcodegen || echo xcodegen)}" generate
