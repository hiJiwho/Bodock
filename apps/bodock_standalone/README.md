# Bo-dock Standalone Runner (`apps/bodock_standalone`)

시스템 모듈 등 호스트 의존 모듈(`store`, `auth`, `school`, `neis`, `cloud-core` 등)을 제외한 `.BDM` 모듈(예: `tbp-viewer`, `pdf-viewer`, 1st/2nd/3rd-party 모듈)을 **`.BDM` 파일 + `bodock_kernel`만 결합해 단독 Flutter 앱으로 실행**하는 경량 호스트 셸입니다.

## 실행 방법

### 1. 로컬 `.BDM` 파일로 실행
```bash
flutter run -- --bdm=/path/to/tbp-viewer.flutter.BDM
```

### 2. 번들 Asset `.BDM`으로 빌드/실행
```bash
flutter run --dart-define=BDM_ASSET=assets/pdf-viewer.flutter.BDM --dart-define=APP_TITLE="PDF 뷰어"
```

### 3. 코드에서 직접 임베드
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
