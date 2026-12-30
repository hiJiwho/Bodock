# 인스톨러 패키징 스펙·스크립트 (Bo-dock · Codock Studio)

작성: 2026-12-28 · 위치: `tools/installer_packaging/` (Bodock 저장소)

## 구성

| 경로 | 내용 |
| :--- | :--- |
| `INSTALLER_PACKAGING_SPEC.md` | **메인 스펙 문서** — 3채널(웹 온라인 설치기 / macOS `.app` / Windows `.msi` / Windows `.appx`)의 정확한 스펙·아이덴티티·경로·서명·테스트 체크리스트·CI 스케치 |
| `windows/msi/Bo-dock.wxs`, `Codock.wxs` | WiX Toolset v3.14 per-user MSI 제품 파일 (UpgradeCode 고정, `%LOCALAPPDATA%\Programs\<앱>`, 바로가기, HKCU 등록) |
| `windows/msi/build_msi.ps1` | zip 해제 → `heat` harvest → `candle` → `light` → MSI + SHA-256 |
| `windows/appx/AppxManifest.Bodock.xml`, `AppxManifest.Codock.xml` | MSIX(.appx) 매니페스트 (full-trust Win32, `runFullTrust`, `Windows.Desktop ≥ 10.0.17763`) |
| `windows/appx/build_appx.ps1` | 스테이징 → 매니페스트 버전/Publisher 치환 → 타일 자산 → `MakeAppx pack` → (옵션) `signtool sign` |
| `windows/appx/make_assets.py` | 아이콘 PNG → MSIX 타일 5종(50/44/150/310×150/620×300) 생성 (Pillow) |
| `macos/build_app_zip.sh` | `ditto` 기반 `.app.zip` 재패키징 + `codesign`(옵션) + `verify_app_bundle.py` 검증 |
| `macos/verify_app_bundle.py` | `.app` 번들/zip 정적 검증기 (`Info.plist` 값, 실행 비트, 심링크 보존, 아이콘, URL 스킴) |
| `tests/validate_packaging.py` | 로컬에서 돌아가는 정적 검증 (XML, apps.json 정합, GUID, 타일 크기, 실제 zip 검증, bash -n) |
| `patches/web_installer_live_progress.patch` | **웹 설치기 실시간 진행률 패치** — `hosting/install/install.sh` 에 `GET /progress`(+단계별 set_progress, download 퍼센트) · `app.js` 에 500ms `/progress` 폴링 추가 (unified diff). 적용본은 `feat/installer-live-progress` 브랜치에 포함됨 (테스트: `test_local_bridge_and_static.py` 15/15 · `test_web_installer.mjs` 11/11 · `test_round29~40` 전부 PASS). |

## 검증 실행 (이 환경에서 실제 실행)

```
$ python3 tools/installer_packaging/tests/validate_packaging.py
... 30 PASS ...
ALL PACKAGING STATIC CHECKS PASSED
```

- `verify_app_bundle.py` 를 **실제 라이브 `bodock-launcher-macos.zip`** (33,348,340 B, v0.9.8)에 실행 → PASS
  (bundle `Bo-dock.app`, `CFBundleIdentifier=com.launcher3.launcher3App`, 실행비트 755, 심링크 9개 보존, URL 스킴 `bodock`·`boardest`, 아이콘 `AppIcon.icns`).
- `bodock-launcher-windows.zip`(22,022,862 B) 루트에 `launcher3_app.exe` 존재 확인 → MSI/MSIX 경로 정합.
- 기존 웹 설치기 자동 테스트: `python3 tools/installer_tests/test_local_bridge_and_static.py` → **15/15 OK**.
- **`/progress` 패치 적용 후** 재검증 (Node v22.12.0 로컬 설치해 실행): `test_web_installer.mjs` **11/11 PASS**, `test_round29~40` 전부 rc=0 (합 51 pass), `test_local_bridge_and_static.py` **15/15 OK**, 라이브 브리지 `GET /progress` → 200 `{"status":"ok",...,"progress":{"phase":"idle",...}}` 확인.

## 미수행 / 다음 단계

1. **실기 빌드·설치 검증은 Windows/macOS 실기 필요** — 이 리눅스 환경에는 WiX/Windows SDK/`candle`/`MakeAppx`/macOS `codesign`이 없다.
   - Windows: `Ip` (Windows LTSC 2021) 에서 `msiexec /i … /qn` → 설치경로/바로가기/제거 확인 (스펙 §3.4)
   - MSIX는 서명 인증서(자체서명 가능) + 신뢰 등록 후 `Add-AppxPackage` → **스토어 A/B 업데이터 호환성**을 먼저 확인 (스펙 §4.4)
2. 기존 웹 설치기(Track W) 브라우저 모드에는 **중간 진행률 표시가 없다** (`POST /install` 블로킹; `progress` 이벤트는 WebView2 `Install.exe` 경로에만 존재). → `GET /progress` 경량 폴링 추가가 다음 커밋 후보 (스펙 §5).
3. 본 스펙/스크립트는 `hiJiwho/Bodock`의 `docs/installer-packaging-spec` 브랜치(`tools/installer_packaging/`)에 보존됨. 실기 빌드 검증(Windows/macOS) 후 머지·CI 편입 여부 결정 필요.
