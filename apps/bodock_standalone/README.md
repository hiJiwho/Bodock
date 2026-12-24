# Bo-dock Standalone Runner (`apps/bodock_standalone`)

시스템 모듈 등 호스트 의존 모듈(`store`, `auth`, `school`, `neis`, `cloud-core` 등)을 제외한 `.BDM` 모듈(예: `tbp-viewer`, `pdf-viewer`, 1st/2nd/3rd-party 모듈)을 **`.BDM` 파일 + `bodock_kernel`만 결합해 단독 Flutter 앱(Windows / Web)으로 실행**하는 경량 호스트 셸입니다.

## 실행 방법

### 1. 로컬 `.BDM` 파일로 실행
```bash
# = 구분자 또는 공백 구분자 모두 지원 (Windows Runner와 동일)
flutter run -- --bdm=/path/to/tbp-viewer.flutter.BDM
flutter run -- --bdm /path/to/tbp-viewer.flutter.BDM --title "TBP 뷰어"

# Windows 패키징 실행 파일에 직접 전달 또는 탐색기 드래그 앤 드롭
bodock_standalone.exe "C:\modules\tbp-viewer.flutter.BDM"
```

### 2. 원격 HTTPS `.BDM` URL로 실행
```bash
# 데스크톱 CLI
flutter run -- --bdm-url=https://example.com/demo.web.BDM --title="데모 모듈"

# 빌드 타임 지정
flutter run --dart-define=BDM_URL=https://example.com/demo.web.BDM --dart-define=APP_TITLE="데모 모듈"
```
Web에서는 `?bdm=<https-url>` 쿼리 파라미터로 실행할 수 있으며, 다른 출처(Cross-Origin) URL은 사용자 확인 화면을 거친 뒤 로드됩니다.

### 3. 번들 Asset `.BDM`으로 빌드/실행
```bash
flutter run --dart-define=BDM_ASSET=assets/pdf-viewer.flutter.BDM --dart-define=APP_TITLE="PDF 뷰어"
```

### 4. 지원 CLI 옵션 / `--dart-define`

| CLI 플래그 (`=` 및 공백 분리 모두 지원) | `--dart-define` | 설명 |
|---|---|---|
| `--bdm` | `BDM_FILE` | 로컬 `.BDM` 파일 경로 (또는 `http(s)://` URL) |
| `--bdm-url` | `BDM_URL` | 원격 `.BDM` URL |
| `--bdm-asset` | `BDM_ASSET` | 번들 Asset `.BDM` 경로 |
| `--module` | `MODULE_ID` | 모듈 ID 오버라이드 |
| `--title` | `APP_TITLE` | 창 제목 오버라이드 (`Runner` + Flutter 양쪽 반영) |

### 5. 코드에서 직접 임베드
```dart
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';

void main() {
  runApp(
    const BodockStandaloneApp(
      source: BodockStandaloneBdmSource.asset('assets/tbp-viewer.flutter.BDM'),
    ),
  );
}
```

## 빌드 및 패키징

### Windows 단독 실행 ZIP (`bodock-standalone-windows.zip`)
```powershell
cd apps/bodock_standalone
flutter pub get
flutter build windows --release --no-tree-shake-icons
Compress-Archive -Path build/windows/x64/runner/Release/* -DestinationPath bodock-standalone-windows.zip -Force
```
- `windows/CMakeLists.txt`에서 일치하는 MSVC C++ 런타임 DLL(`msvcp140.dll`, `vcruntime140*.dll`)을 함께 번들링합니다.
- `Runner.rc` 기본 Fallback 버전은 `pubspec.yaml`(`0.9.7+0`)과 동기화됩니다.

### Web 단독 실행 ZIP (`bodock-standalone-web.zip`)
```bash
cd apps/bodock_standalone
flutter pub get
flutter build web --release --no-tree-shake-icons --no-wasm-dry-run
(cd build/web && zip -rq ../../bodock-standalone-web.zip .)
```

### CI 자동 산출물 (`.github/workflows/build.yml`)
- `bodock-standalone-windows`: `bodock-standalone-windows.zip` (`bodock_standalone.exe` 존재·비공백 검증 포함)
- `bodock-standalone-web`: `bodock-standalone-web.zip` (`index.html`, `main.dart.js` 존재·비공백 검증 포함)

## 원클릭 독립 Windows 앱으로 모듈(`.BDM`) 패키징
`tools/pack_standalone_app.ps1` 스크립트로 `.BDM` 파일과 `bodock-standalone-windows.zip` (또는 빌드된 `Release` 폴더)을 하나의 독립 실행 폴더(및 선택적 ZIP)로 묶을 수 있습니다.

```powershell
pwsh tools/pack_standalone_app.ps1 `
  -BdmPath .\my-tool.web.BDM `
  -StandaloneZip .\bodock-standalone-windows.zip `
  -OutputDir .\dist\my-tool-standalone `
  -Title "My Tool" `
  -OutputZip .\dist\my-tool-standalone-windows.zip
```
- 생성된 폴더에는 `bodock_standalone.exe`, `<모듈>.BDM`, `standalone_bundle.json`이 함께 배치됩니다.
- CLI 인자나 `--dart-define` 없이 `bodock_standalone.exe`를 더블 클릭하면:
  1. 같은 폴더의 `standalone_bundle.json`(`bdmFile`, 선택 `title`/`moduleId`)을 우선 읽어 자동 실행합니다.
  2. `standalone_bundle.json`이 없으면 실행 파일 옆에 **`.BDM` 파일이 정확히 1개** 있을 때 자동으로 실행합니다(0개 또는 2개 이상이면 시작 화면 표시).
