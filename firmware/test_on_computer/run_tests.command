#!/bin/bash
# Runs the Smartcast firmware test on a Mac. Needs the command line tools: xcode-select --install
cd "$(dirname "$0")" || exit 1
clang++ -std=c++17 -I mock firmware_test.cpp -o firmware_test && ./firmware_test
