#!/bin/sh
# Bundles viewer.js and the parts of three.js it uses into one offline script.
# Run `npm install` here first. ESBUILD and NODE_PATH may point elsewhere.
set -e
cd "$(dirname "$0")"
${ESBUILD:-node_modules/.bin/esbuild} viewer.js --bundle --minify --format=iife \
  --target=es2020,safari15 --legal-comments=none \
  --outfile=../../assets/scooter_3d/viewer.js
