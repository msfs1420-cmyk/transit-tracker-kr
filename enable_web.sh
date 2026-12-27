#!/usr/bin/env bash
set -euo pipefail

mkdir -p .github/workflows web

# 1. 웹 기본 index.html / manifest 보강용 폴더 확보 (flutter create --platforms=web가 채움)
cat <<'EOF' > .github/workflows/deploy-web.yml
name: Build & Deploy Web (GitHub Pages)

on:
  push:
    branches: [ "main" ]
  workflow_dispatch:

permissions:
  contents: read
  pages: write
  id-token: write

concurrency:
  group: "pages"
  cancel-in-progress: true

jobs:
  build-web:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: "3.27.0"
          channel: "stable"
          cache: true
      - name: Create web platform files
        run: flutter create . --platforms=web --org com.msfs1420.transit
      - name: Patch web title & base href
        run: |
          python3 -c '
          p = "web/index.html"
          s = open(p, encoding="utf-8").read()
          s = s.replace("<title>transit_tracker_kr</title>", "<title>콩버스 · 콩철</title>")
          open(p, "w", encoding="utf-8").write(s)
          '
      - run: flutter pub get
      - run: flutter build web --release --base-href "/transit-tracker-kr/" --no-tree-shake-icons
      - uses: actions/upload-pages-artifact@v3
        with:
          path: build/web

  deploy:
    needs: build-web
    runs-on: ubuntu-latest
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    steps:
      - id: deployment
        uses: actions/configure-pages@v5
      - uses: actions/deploy-pages@v4
EOF

echo "✅ GitHub Pages 웹 배포 워크플로우 생성 완료"
