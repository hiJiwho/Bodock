#!/usr/bin/env bash
# 사용: build_web_module.sh <first|sys> <module_id> [--scaffold-only]
# 모듈 main.dart(Widget buildRoot())를 얇은 Flutter Web 호스트로 감싸 out/<tier>-<id>/ 로 빌드(Cloudflare Pages용).
# 사용: build_web_module.sh --all-scaffold  → 전체 모듈 스캐폴드만 생성(빌드 안 함)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
gen() { # tier id
  local tier="$1" id="$2" src proj name
  case "$tier" in first) src="$ROOT/Bodock-firstmod/evc_modules/$id";; sys) src="$ROOT/Bodock-sysmod/evc_modules/$id";; *) echo "tier=first|sys"; exit 2;; esac
  [ -f "$src/main.dart" ] || { echo "no main.dart: $src"; return 1; }
  proj="$HERE/generated/$tier-$id"; name="bdm_$(echo "$tier$id" | tr -c 'a-zA-Z0-9\n' '_')"
  mkdir -p "$proj/lib" "$proj/web"
  cp "$src/main.dart" "$proj/lib/module_main.dart"
  [ -f "$src/manifest.json" ] && cp "$src/manifest.json" "$proj/manifest.json"
  cat > "$proj/pubspec.yaml" <<Y
name: $name
description: Bodock web host for module $tier/$id
publish_to: none
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
  http: any
  crypto: any
  archive: any
  bodock_root:
    path: ../../bodock_root_web
flutter:
  uses-material-design: true
Y
  cat > "$proj/lib/main.dart" <<D
import 'package:flutter/material.dart';
import 'module_main.dart' as mod;

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Bodock · $id',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorSchemeSeed: const Color(0xFF00BFA5),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
      ),
      home: Scaffold(body: SafeArea(child: mod.buildRoot())),
    ));
D
  cat > "$proj/web/index.html" <<H
<!DOCTYPE html>
<html lang="ko"><head><base href="\$FLUTTER_BASE_HREF"><meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Bodock · $id</title></head>
<body><script src="flutter_bootstrap.js" async></script></body></html>
H
  echo "$proj"
}
if [ "${1:-}" = "--all-scaffold" ]; then
  for t in first sys; do d="$ROOT/Bodock-$([ $t = first ] && echo firstmod || echo sysmod)/evc_modules"
    for m in "$d"/*/; do gen "$t" "$(basename "$m")" >/dev/null || true; done; done
  echo "scaffolds in $HERE/generated"; exit 0
fi
tier="${1:?tier}"; id="${2:?id}"
proj="$(gen "$tier" "$id")"; out="$HERE/out/$tier-$id"
cd "$proj"
[ -d android ] || flutter create --platforms=web --project-name "$(grep '^name:' pubspec.yaml | cut -d' ' -f2)" . >/dev/null
# flutter create가 덮어쓴 lib/main.dart·web/index.html 복구
gen "$tier" "$id" >/dev/null
[ "${3:-}" = "--scaffold-only" ] && exit 0
flutter pub get
flutter build web --release --base-href / --dart-define=BODOCK_MODULE_ID="$id" --dart-define=BODOCK_MODULE_TIER="$tier"
mkdir -p "$out"; cp -R build/web/. "$out/"
cat > "$out/_headers" <<'HD'
/*
  Cache-Control: public, max-age=300
/canvaskit/*
  Cache-Control: public, max-age=31536000, immutable
HD
cat > "$out/.assetsignore" <<'AI'
wrangler.toml
.assetsignore
.last_build_id
*.map
canvaskit/
AI
cat > "$out/wrangler.toml" <<W
name = "bodock-mod-$tier-$id"
compatibility_date = "2026-01-01"

[assets]
directory = "."
not_found_handling = "single-page-application"
W
echo "빌드 완료: $out  (배포: npx wrangler deploy --config $out/wrangler.toml)"
