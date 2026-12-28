# Bo-dock · Codock — 인스톨러 / 패키지 배포 스펙 (macOS `.app` · Windows `.appx` · Windows `.msi`)

> 작성: 2026-12-28 (슬롯 3) · 기준 리비전: `hiJiwho/Bodock` main (`apps.json` Track W, 12-28 09:09Z) · `Bodock-releases` latest `v0.9.8` (`d06afb7c`) · `Codock` main `0.9.8` (`com.bodock.codock`)
> 목적: 현재의 **웹 안내형 온라인 설치기**(`install.753210.xyz` + `install.ps1` / `install.sh` 로컬 브릿지 `127.0.0.1:54321` + `Install.exe` WebView2 런처)에 더해, **오프라인/정적 설치 파일 3종**의 정확한 스펙과 빌드 스크립트를 정의한다.

---

## 0. TL;DR — 배포 채널 매트릭스

| 채널 | 산출물 | 대상 | 설치 위치 | 서명 |
| :--- | :--- | :--- | :--- | :--- |
| 웹 온라인 설치기 (기존 Track W) | `install.753210.xyz` 웹 + `install.ps1`/`install.sh` + `BoDock-Install.exe`/`Codock-Install.exe` | Windows · macOS · Android | `%LOCALAPPDATA%\Programs\<앱>` / `/Applications` (폴백 `~/Applications`) | 없음(사용자 영역 무권한) |
| **macOS `.app`** (제안·검증) | `Bo-dock-<ver>-macos-<arch>.app.zip` (내부 `Bo-dock.app`) / `Codock Studio-<ver>-<arch>-mac.app.zip` | macOS 12+ | `/Applications/Bo-dock.app` (사용자 드래그) | ad-hoc `codesign -s -` (배포 시 Developer ID + notarization 권장) |
| **Windows `.msi`** (WiX 3.14) | `Bo-dock-<ver>-x64.msi` / `CodockStudio-<ver>-x64.msi` | Windows 10/11 · LTSC 2019+ (x64) | `%LOCALAPPDATA%\Programs\Bo-dock` / `...\Codock Studio` (per-user, 관리자 권한 불필요) | Authenticode(선택, `signtool`), 없으면 SmartScreen 경고 |
| **Windows `.appx` (MSIX)** (선택) | `Bo-dock-<ver>-x64.msix` / `CodockStudio-<ver>-x64.msix` | Windows 10 1809+ (LTSC 2019+) x64 | `WindowsApps` (MSIX 격리) | **필수**: 패키지 서명(.pfx) + 인증서 신뢰(자체서명이면 **신뢰된 사람**에 루트 설치 필요) |

> ⚠️ **권장도**: Windows 기본 배포는 **MSI(per-user, `%LOCALAPPDATA%\Programs\<앱>`)**. MSIX(`.appx`)는 (a) 서명 인증서 필수, (b) `WindowsApps` 읽기 전용으로 인해 Bodock의 `store` A/B 모듈 업데이터(앱 폴더 쓰기) 호환성 리스크가 있어 **옵션 채널**로 둔다. (Track W 문서 `docs/INSTALLERS_DEPLOY.md` §1도 기존 MSIX 채널을 폐기한 이력이 있음 — 본 스펙은 "오프라인 패키지 옵션"으로 부활.)
> macOS는 이미 `Bo-dock.app` 번들이 릴리스 zip에 그대로 들어 있으므로 `ditto` 재패키징 + 트리 검증 + (선택) 서명 검증으로 끝난다.

---

## 1. 공통 사실(실측)

### 1.1 현재 `apps.json`의 설치 규칙 (`hosting/install/apps.json`)

| 앱 | id | Windows installDir / exe | macOS |
| :--- | :--- | :--- | :--- |
| Bodock | `bodock` | `%LOCALAPPDATA%\Programs\Bo-dock` · `launcher3_app.exe` · 바로가기 `Bodock` | `/Applications` (폴백 `~/Applications`) · `Bo-dock.app` |
| Codock Studio | `codock` | `%LOCALAPPDATA%\Programs\Codock Studio` · `Codock Studio.exe` · 바로가기 `Codock Studio` | `/Applications` · (electron-builder zip) |

### 1.2 릴리스 아티팩트 (실측, `v0.9.8`, `release-manifest.json`)

| 파일 | 크기 | SHA-256 (앞 12자) | 구조(목록 확인) |
| :--- | ---: | :--- | :--- |
| `bodock-launcher-windows.zip` | 22,022,862 B | `9ceb69597e13` | **루트 플랫**: `launcher3_app.exe`(147,456 B), `flutter_windows.dll`, `data/app.so`(23.9 MB), `data/flutter_assets/**`, `webview_windows_plugin.dll`, `WebView2Loader.dll`, `vcruntime140*.dll`, `msvcp140*.dll`, `concrt140.dll`, `dartjni.dll` (총 33 엔트리) |
| `bodock-launcher-macos.zip` | 33,348,340 B | `19c0d64fba88` | 단일 `Bo-dock.app/` 번들(84 엔트리): `Contents/MacOS/Bo-dock`, `Contents/Info.plist`, `Contents/Resources/AppIcon.icns`, `Contents/Frameworks/{FlutterMacOS,objective_c}.framework` … `_CodeSignature/CodeResources` |
| `bodock-launcher-android.apk` | 105,530,687 B | `ea62983fd3fc` | Android APK |
| `Codock.Studio-0.5.1-win.zip` | (145.4 MB, Codock releases) | — | electron-builder win unpacked zip (`Codock Studio.exe` + `resources/` …) |
| `Codock.Studio-0.5.1-arm64-mac.zip` / `-mac.zip` | (135.8 / 140.0 MB) | — | electron-builder mac zip (`Codock Studio.app`) |
| `Codock.Studio.Setup.0.5.1.exe` | 111.9 MB | — | NSIS (electron-builder `nsis.oneClick=false`) — **기존 Windows 인스톨러** |

### 1.3 `Bo-dock.app/Contents/Info.plist` 핵심 값 (실측)

| 키 | 값 |
| :--- | :--- |
| `CFBundleIdentifier` | `com.launcher3.launcher3App` |
| `CFBundleExecutable` | `Bo-dock` |
| `CFBundleName` / `CFBundleIconFile` | `Bo-dock` / `AppIcon` |
| `CFBundleShortVersionString` / `CFBundleVersion` | `0.9.8` / `0` |
| `LSMinimumSystemVersion` | `12.0` |
| `CFBundleURLSchemes` | `bodock`, `boardest` (deeplink, `com.bodock.class.deeplink`) |
| `NSHumanReadableCopyright` | `Copyright © 2026 com.launcher3. All rights reserved.` |

### 1.4 Codock electron-builder 설정 (`scripts/electron-signing-config.cjs`, 실측)

- `appId: 'com.bodock.codock'`, `productName: 'Codock Studio'`, `directories.output: 'release'`
- win: `nsis`(x64, `oneClick:false`, `allowToChangeInstallationDirectory:true`) + `zip`(x64)
- mac: `zip` + `dmg` (arm64, x64), `hardenedRuntime:true`, `notarize`는 환경변수 시 활성, 서명 없으면 `identity:null`
- linux: AppImage + tar.gz

### 1.5 버전 표기 규칙 (MSI/MSIX 필수)

- 패키지 매니저는 `major.minor.patch.revision` 4자리 숫자만 받는다.
- `0.9.8` → **`0.9.8.0`**; `0.5.1` → `0.5.1.0`. 프리릴리스 접미사(`-beta`, `+0`)는 **표기에서 제외**(`DisplayName`/`Description`에만 넣는다).

---

## 2. macOS `.app` 스펙

### 2.1 산출물 이름

| 앱 | 파일 | 내부 번들 |
| :--- | :--- | :--- |
| Bodock | `Bo-dock-<ver>-macos-universal.app.zip` (또는 기존 `bodock-launcher-macos.zip` 이름 유지) | `Bo-dock.app` |
| Codock | `Codock.Studio-<ver>-<arch>-mac.app.zip` (electron-builder 산출 `Codock.Studio-<ver>-<arch>-mac.zip` 와 동일 내용) | `Codock Studio.app` |

### 2.2 번들 요건(검증 체크리스트)

- [ ] `Bo-dock.app/Contents/MacOS/Bo-dock` 실행 비트(`-rwxr-xr-x`) 유지 — **`ditto`/`zip -y`로 압축**(일반 `zip`은 심볼릭 링크를 끊는다: `Contents/Frameworks/*/Versions/Current` 등).
- [ ] `Contents/Info.plist` 존재 + `CFBundleIdentifier`·`CFBundleShortVersionString` = 릴리스 버전, `LSMinimumSystemVersion` ≥ 12.0.
- [ ] `Contents/Frameworks/*.framework` 심링크 구조 유지.
- [ ] `codesign --verify --deep --strict --verbose=2 Bo-dock.app` 통과(현재 zip의 `_CodeSignature`는 ad-hoc 서명).
- [ ] `spctl -a -vv` 결과를 기록(ad-hoc 서명은 Developer ID가 없으므로 Gatekeeper가 "확인되지 않은 개발자"로 안내 → 사용자는 우클릭-열기 또는 `xattr -dr com.apple.quarantine`).
- [ ] (선택) Developer ID 배포 시: `codesign --force --deep --options runtime --timestamp --sign "Developer ID Application: …"` → `xcrun notarytool submit … --wait` → `xcrun stapler staple Bo-dock.app`.

### 2.3 압축·배포 절차 (`macos/build_app_zip.sh`)

```
ditto -c -k --sequesterRsrc --keepParent Bo-dock.app Bo-dock-<ver>-macos.app.zip
shasum -a 256 …  → SHA256SUMS.txt / release-manifest.json 갱신
```

- `install.sh`(Track W)의 macOS 설치는 `/Applications`(쓰기 불가 시 `~/Applications`)에 zip 해제 후 `xattr -dr com.apple.quarantine`을 적용한다 — 오프라인 `.app.zip`도 같은 규칙을 안내문에 적는다.

---

## 3. Windows `.msi` 스펙 (WiX Toolset v3.14)

### 3.1 산출물 / 식별자 (고정 GUID — 한 번 정하면 절대 불변)

| 항목 | Bodock | Codock Studio |
| :--- | :--- | :--- |
| MSI 파일 | `Bo-dock-<ver>-x64.msi` | `CodockStudio-<ver>-x64.msi` |
| `Product/@Name` | `Bo-dock` | `Codock Studio` |
| `Product/@Manufacturer` | `753210` | `753210` |
| `Product/@Version` | `0.9.8.0` | `0.9.8.0` |
| `UpgradeCode` (고정) | `7A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D` | `8B2C3D4E-5F60-4B7C-9D8E-0F1A2B3C4D5E` |
| `InstallScope` / Platform | `perUser` / `x64` | `perUser` / `x64` |
| INSTALLDIR | `[LocalAppDataFolder]Programs\Bo-dock` | `[LocalAppDataFolder]Programs\Codock Studio` |
| 주 실행 파일 | `launcher3_app.exe` | `Codock Studio.exe` |
| 바로가기 | 바탕화면 `Bodock` · 시작메뉴 `Bodock` | 바탕화면 `Codock Studio` · 시작메뉴 `Codock Studio` |
| 아이콘 | `app_icon.ico` (`apps/bodock_class/windows/runner/resources/app_icon.ico`) | electron-builder 리소스 아이콘 |
| 등록 키 | `HKCU\Software\753210\Bo-dock` | `HKCU\Software\753210\Codock Studio` |

> `UpgradeCode`는 예시값이며 **실제 배포 전에 한 번 확정**(새 GUID 생성)해서 고정해야 한다. 같은 UpgradeCode로 `Version`만 올리면 `MajorUpgrade`가 자동 업그레이드한다(제어판 "앱 및 기능"에 하나만 남음).

### 3.2 설치 동작

1. `bodock-launcher-windows.zip` 내용을 INSTALLDIR로 해제(파일트리는 `harvest`로 자동 생성).
2. 바탕화면·시작메뉴 바로가기 생성(모두 **per-user**, HKCU).
3. **관리자 권한 불필요**(`InstallScope="perUser"`, UAC 없음) — Track W 온라인 설치기와 같은 경로(`%LOCALAPPDATA%\Programs\…`)를 사용하므로 두 채널이 같은 폴더를 공유한다(중복 설치 방지: 이미 설치돼 있으면 같은 MSI 업그레이드 규칙으로 대체).
4. 제거 시: 바로가기·폴더·HKCU 키 제거. **사용자 데이터**(`%APPDATA%\…`, `%LOCALAPPDATA%\Bo-dock` 등)는 남긴다.
5. 레지스트리(시스템), 서비스, 데몬, 파일 연결은 건드리지 않는다.

### 3.3 빌드 절차 (`windows/msi/build_msi.ps1`)

```powershell
# 전제: WiX Toolset v3.14 (candle.exe / light.exe / heat.exe) — choco install wixtoolset
#       또는 GitHub wix314-binaries.zip 압축 해제 후 PATH에 bin 폴더
./build_msi.ps1 -App bodock -Version 0.9.8 -SourceZip bodock-launcher-windows.zip -OutDir release
#  1) stage\ 로 zip 해제
#  2) heat dir stage -gg -g1 -srd -sfrag -sreg -dr INSTALLDIR -cg AppFiles -var var.SourceDir -out Harvest.wxs
#  3) candle Product.wxs Harvest.wxs -arch x64 -dSourceDir=stage -out obj\
#  4) light -out Bo-dock-0.9.8-x64.msi obj\Product.wixobj obj\Harvest.wixobj -ext WixUIExtension
#  5) SHA-256 출력 → release-manifest.json 후보 라인
```

- `Bo-dock.wxs` / `Codock.wxs` = `windows/msi/` 참고(디렉터리·바로가기·Feature 고정부, 파일 목록은 heat이 생성).
- 로그: `msiexec /i Bo-dock-0.9.8-x64.msi /qn /l*v msi.log`.

### 3.4 테스트 체크리스트 (대상: `Ip` Windows LTSC 2021, x64)

- [ ] `msiexec /i Bo-dock-0.9.8-x64.msi /qn` 종료코드 0 (UAC 프롬프트 없음).
- [ ] `%LOCALAPPDATA%\Programs\Bo-dock\launcher3_app.exe` 존재, 실행 시 Bodock 창 표시.
- [ ] 바탕화면 "Bodock" · 시작메뉴 "Bodock" 바로가기 동작.
- [ ] 제어판 → 앱 및 기능에 `Bo-dock 0.9.8` 항목 존재(제거 가능).
- [ ] `msiexec /x Bo-dock-0.9.8-x64.msi /qn` 후 설치폴더·바로가기 제거, 사용자 데이터 유지.
- [ ] 같은 버전 재설치 / 상위 버전 설치 시 MajorUpgrade 정상.
- [ ] Codock Studio도 동일 절차(Codock.Studio-<ver>-win.zip 기준).

---

## 4. Windows `.appx`(MSIX) 스펙

### 4.1 패키지 아이덴티티

| 항목 | Bodock | Codock Studio |
| :--- | :--- | :--- |
| `<Identity Name>` | `753210.Bodock` | `753210.CodockStudio` |
| `<Identity Publisher>` | `CN=753210` (서명 인증서 subject와 **정확히 일치**해야 함) | `CN=753210` |
| `Version` | `0.9.8.0` | `0.9.8.0` |
| `ProcessorArchitecture` | `x64` | `x64` |
| `Application Id` | `Bodock` | `Codock` |
| `Executable` | `Bo-dock\launcher3_app.exe` | `Codock Studio\Codock Studio.exe` |
| `EntryPoint` | `Windows.FullTrustApplication` | `Windows.FullTrustApplication` |
| Capabilities | `rescap:Capability Name="runFullTrust"` | 동일 |
| TargetDeviceFamily | `Windows.Desktop`, MinVersion `10.0.17763.0`, MaxVersionTested `10.0.22621.0` | 동일 |

### 4.2 패키지 폴더 레이아웃

```
pkg/
  AppxManifest.xml
  Assets/
    StoreLogo.png            (50×50)
    Square44x44Logo.png      (44×44)
    Square150x150Logo.png    (150×150)
    Wide310x150Logo.png      (310×150)
    SplashScreen.png         (620×300)
  Bo-dock/ …                 ← bodock-launcher-windows.zip 해제 결과 그대로 (launcher3_app.exe, data/, *.dll)
```

- 아이콘 원본: `apps/bodock_class/web/icons/Icon-512.png` / `windows/runner/resources/app_icon.ico` → `make_assets.py`로 리사이즈 생성(알파 보존 RGBA PNG).
- Codock: `Codock Studio/…` 폴더에 `Codock.Studio-<ver>-win.zip` 해제 결과.

### 4.3 빌드 (`windows/appx/build_appx.ps1`)

```powershell
# Windows SDK: MakeAppx.exe / SignTool.exe (C:\Program Files (x86)\Windows Kits\10\bin\<sdk>\x64)
./build_appx.ps1 -App bodock -Version 0.9.8 -SourceZip … -Out MSIX\Bo-dock-0.9.8-x64.msix
./build_appx.ps1 -App bodock -Sign -Pfx cert.pfx -PfxPassword …    # SignTool sign /fd SHA256 /f cert.pfx /p … /v msix
```

- 서명 인증서: 자체서명(테스트)은 `New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=753210" -CertStoreLocation Cert:\CurrentUser\My` → `.pfx` 내보내기 + **`Cert:\LocalMachine\Root`(또는 CurrentUser\Root) 신뢰 등록** 후 설치.
- 설치: `Add-AppxPackage -Path .\Bo-dock-0.9.8-x64.msix` (또는 더블클릭 → "설치").
- 해제: `Get-AppxPackage 753210.Bodock | Remove-AppxPackage`.

### 4.4 MSIX 제약 / 리스크 (반드시 공지)

1. **서명 없으면 설치 불가** — "앱 패키지를 열 수 없습니다" 오류. 자체서명이면 인증서 신뢰 등록 필요(사용자 부담).
2. `WindowsApps`는 **읽기 전용** — Bodock의 스토어 A/B 업데이터(`sys-store` 가 앱 폴더에 모듈을 쓴다)와 충돌할 수 있다. MSIX를 기본 채널로 쓰지 않고(옵션), 반드시 실기(`Ip`)에서 "스토어에서 모듈 설치 → 재시작"까지 검증한다.
3. 축약형 `AppExecutionAlias`·파일 연결은 넣지 않는다(현 `apps.json`과 동일한 실행 경로만 제공).
4. MSIX는 사용자 계정 단위 설치이며 관리자 권한이 필요 없다.

---

## 5. 기존 웹 안내형 온라인 설치기 (Track W) 상태 — 2026-12-28 슬롯3 점검

- 구성(실측): `hosting/install/`(웹 UI) + `install.ps1`(PowerShell HttpListener, 36 KB) + `install.sh`(python3 `ThreadingHTTPServer`, 34 KB) + `Install.exe`(WebView2 런처, C#) + `BoDockInstaller.cs` 레거시.
- 브릿지: `127.0.0.1:54321` 루프백 전용, Origin 화이트리스트(`https://*.install.753210.xyz`), PNA 헤더, `GET /ping` · `POST /install`(요청 완료까지 블로킹 응답).
- 자동 테스트: `python3 tools/installer_tests/test_local_bridge_and_static.py` → **15/15 OK** (본 슬롯에서 실행).
- **갭(제안)**: 브라우저(명령어 복사·붙여넣기) 모드에서는 `POST /install`이 끝날 때까지 UI에 중간 진행률이 없다(WebView2 `Install.exe` 경로에서만 `progress` 메시지가 온다). → 로컬 에이전트에 경량 `GET /progress`(단계/percent/메시지 JSON, `install.sh`의 스레드 안전 dict + `install.ps1`의 lock) 를 추가하고, `app.js`가 `INSTALLING` 동안 500 ms 폴링해 `progress-log`에 줄을 쌓는 것이 다음 커밋 후보.

### 5.1 오프라인 패키지와의 관계

- 세 채널 모두 같은 설치 경로(Windows `%LOCALAPPDATA%\Programs\<앱>`, macOS `/Applications`)를 쓴다 → 온라인 설치기 이후 오프라인 MSI/MSIX로 재설치해도 같은 폴더를 덮어쓴다.
- MSI 설치 후에도 Bodock 내부 업데이트는 기존 A/B 스토어(`sys-store`)를 그대로 사용한다.
- 릴리스마다 `release-manifest.json`/`SHA256SUMS.txt`에 `.msi`/`.msix`/`.app.zip` 해시를 추가한다.

---

## 6. CI 연동 스케치 (Bodock `.github/workflows/build.yml`)

| 잡 | 러너 | 동작 |
| :--- | :--- | :--- |
| `build-msi` | `windows-latest` | `bodock-launcher-windows.zip` 아티팩트 → `build_msi.ps1`(WiX 설치) → `Bo-dock-<ver>-x64.msi` 업로드 |
| `build-msix` | `windows-latest` | `make_assets.py` + `MakeAppx` + (인증서 시크릿 있으면) `SignTool` → `.msix` 업로드 |
| `build-mac-appzip` | `macos-latest` | Flutter macOS 빌드 결과 `Bo-dock.app` → `ditto` zip + `codesign --verify` → 업로드 |
| `test-installer-static` | `ubuntu-latest` | `python3 tools/installer_tests/test_local_bridge_and_static.py` (15/15) |

> 시크릿: `WINDOWS_MSIX_PFX` (base64) + `WINDOWS_MSIX_PFX_PASSWORD`, (선택) `APPLE_DEV_ID_CERT`/`APPLE_NOTARY_KEY`.
