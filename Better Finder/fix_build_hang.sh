#!/bin/bash
echo "🛑 Checking for stuck swift processes..."
# Kill any processes matching swift-build, swift-driver, swift-frontend
pkill -f swift-build
pkill -f swift-driver
pkill -f swift-frontend
pkill -f swift

echo "🧹 Cleaning .build directory..."
rm -rf .build

echo "🔄 Starting validtion build (VERBOSE mode)..."
# Use debug build first to verify
swift build -v
