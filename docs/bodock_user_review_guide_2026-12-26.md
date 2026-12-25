# Bodock 사용자 전체 리뷰 실행 가이드 (2026-12-26 오전 09:00 / 10:00 / 11:00 KST)

> 본 문서는 2026-12-26 오전 사용자 전체 리뷰에서 **그대로 따라 하며 PASS / FAIL을 기록**할 수 있도록 작성된 실행형 점검 가이드입니다. 비밀값·비밀번호·개인 토큰은 포함하지 않습니다.

---

## 0. 리뷰 전제 조건

| 항목 | 확인 기준 | 비고 |
| --- | --- | --- |
| **기준 커밋** | R38 PR 머지 전: R37 `main` (`8b310c82`, PR #340)<br>R38 PR 머지 후: R38 `fix/round38-pre-review-final-polish` 머지 커밋 | R38 신규 서드파티 오류 진단·브랜딩 통일 검증은 R38 빌드 기준 |
| **실행 산출물** | R37/R38 롤링 빌드 산출물:<br>• Windows: `BoDock-Install.exe` / `launcher3_app.exe`<br>• Android: `bodock-launcher-android.apk`<br>• macOS: `bodock-launcher-macos.zip` (ad-hoc 서명 안내 확인)<br>• Standalone Web: `https://fast.bodock.753210.xyz/` 또는 `bodock-standalone-web.zip` | GitHub Actions `build.yml` 산출물 기준 |
| **데이터 초기화 여부** | **시나리오 A (클린 설치)**: `%APPDATA%\com.launcher3\Bo-dock\`(Windows) 또는 앱 데이터 완전 초기화 후 OOBE부터 시작<br>**시나리오 B (업그레이드)**: 기존 설치 상태(R35/R36 prefs 유지)에서 새 바이너리 덮어쓰기 실행 | Bento 15×9 및 시스템 모듈 등록은 클린/업그레이드 모두 확인 |
| **테스트 계정** | 교사용 일반 Google 계정 1개(비밀값 별도 보관) + 교실 기기용 OTP 연동 대기 화면 | `.bodock.local` 내부 계정은 교사 쓰기 권한 제외 대상 |

---

## 1. 교사 / 교실 8단계 E2E 시나리오

| 단계 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **① 교사 회원가입 (팝업 전용 Google 로그인)** | 1. 로그인/가입 페이지(`bodock-login`)에서 학교·학년·반 등 가입 폼 입력<br>2. 브라우저 팝업 차단을 켠 상태에서 **Google 로그인** 클릭<br>3. 팝업 허용으로 전환 후 `#btnPopupFallback`(**팝업 창으로 다시 Google 로그인**) 클릭 | • 리다이렉트(`signInWithRedirect`) 없이 **무조건 팝업 창**으로만 인증 시도<br>• 팝업 차단 시 경고 배너 표시 + **이미 입력한 가입 폼 값 유지**<br>• 팝업 허용 후 재시도 시 정상 가입 완료 | • `#popupFallbackBox` (`role="alert"`): *"팝업이 차단되어 Google 인증 창이 열리지 않았습니다"*<br>• 폼 입력 필드 값 유지 여부<br>• DevTools 콘솔: `auth/popup-blocked` 처리 후 무오류 | `[ ] PASS`<br>`[ ] FAIL` |
| **② 교사 로그인** | 가입 완료된 교사 계정으로 Bodock 교사 모드 로그인 | 교사 홈(클라우드 메모, TBP 관리, 수업 배포 패널) 정상 진입 | 상단/프로필 영역 교사 이메일·학교 정보 표시, `401/403` 오류 배너 없음 | `[ ] PASS`<br>`[ ] FAIL` |
| **③ TBP 생성** | 교사 모드에서 새 TBP(스마트 교과서) 프로젝트 생성 후 이미지/페이지 1장 이상 추가하여 저장 | TBP 파일 생성 및 목록 즉시 반영 | TBP 목록 카드 노출, 로컬/Drive 저장 완료 토스트 | `[ ] PASS`<br>`[ ] FAIL` |
| **④ TBP 우클릭 핫스팟 생성** | 생성한 TBP 뷰어 열기 → 페이지 위 임의 좌표 **우클릭** → 핫스팟(링크/메모 핀) 생성 후 저장 | 우클릭 컨텍스트 메뉴 열림 → 핀 생성 모달에서 정상 등록 및 즉시 렌더링 | 뷰어 캔버스 위 핫스팟 핀 표시, `tbp_links.json` / RTDB 반영 | `[ ] PASS`<br>`[ ] FAIL` |
| **⑤ 교실 기기로 이동 / 배포** | 교사 모드에서 해당 TBP를 대상 학급(교실 기기)으로 배포/공유 실행 | 학급 공유 목록 및 RTDB/Drive에 배포 성공 | 배포 완료 안내 메시지, 실패 배너 없음 | `[ ] PASS`<br>`[ ] FAIL` |
| **⑥ 교실 기기 OTP 클라우드 로그인** | 교실 기기(전자칠판/PC)에서 CloudDock 연결 → OTP 코드 생성/입력(`clouddock/connect`)으로 교사 계정 연결 | 팝업 기반 인증 완료 후 교실 기기 클라우드 세션 자동 활성화 | CloudDock 위젯 상태 `연결됨` 전환, 교실 공유 TBP 목록 수신 | `[ ] PASS`<br>`[ ] FAIL` |
| **⑦ TBP 클릭 · 열기** | 교실 기기에서 배포된 TBP 카드 클릭하여 TBP 뷰어 실행 | 지연·크래시 없이 TBP 페이지 정상 로드 | 페이지 이미지 선명하게 렌더, 에러 다이얼로그 없음 | `[ ] PASS`<br>`[ ] FAIL` |
| **⑧ 우클릭 핫스팟 유지 확인** | ④에서 만든 핫스팟 핀 위치·동작 확인 후, 앱 종료·재실행 뒤 동일 TBP 다시 열기 | 재시작 후에도 핫스팟 좌표·링크·내용이 **유실 없이 동일하게 유지** | 핫스팟 클릭 시 지정 링크/메모 정상 동작 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 2. Bodock 스토어 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **단일 노출 (중복 0)** | 스토어 홈 진입 → 상단 **빠른 탐색** 칩/선반과 하단 전체 목록 비교 | 빠른 탐색에 노출된 모듈이 하단 목록에 중복 카드(2중 노출)로 나타나지 않음 | 동일 모듈명/ID 카드 개수 = 1 (`quickExplorePool` 분리) | `[ ] PASS`<br>`[ ] FAIL` |
| **세컨드파티 권한 안내** | 세컨드파티(2nd-party) 모듈 카드 선택 → 설치 클릭 | **권한 요청 확인** 모달이 열리고, 각 권한의 한글 설명과 `허용 후 설치` 버튼 표시 | 모달 제목 `권한 요청 확인`, 권한 항목별 설명 줄바꿈 정상 | `[ ] PASS`<br>`[ ] FAIL` |
| **시스템 모듈 배지** | 스토어에서 시스템 필터(`시스템`) 선택 | 핵심 시스템 모듈(시간표·판서·TBP·메시징 등)이 **`최신 · 시스템`** 배지로 표시되며 **`[설치]` 버튼 없음** | 시스템 카드 우측 `최신 · 시스템` 표시, `미설치` 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **200% DPI & 좁은 창 반응형** | 1. Windows 200% 배율(논리 `1368×912`)에서 스토어 탐색<br>2. 창 폭을 `< 560px`로 축소 | 헤더 버튼·검색바·빠른 탐색 선반·모듈 카드 텍스트 잘림(overflow) 없음 | 노란/검정 Overflow 경고 바 0건, 좁은 폭에서 `서드파티 설치` 아이콘 툴팁 정상 | `[ ] PASS`<br>`[ ] FAIL` |
| **R38 신규: 서드파티 평문 JSON `.web.BDM` 설치 실패 안내** | 1. 스토어 상단 **`서드파티 설치`** 버튼 클릭 → `서드파티 모듈 설치` 다이얼로그 열기<br>2. **URL 설치** 탭 또는 **로컬 `.web.BDM` 파일** 탭에서 평문 JSON으로 된 `*.web.BDM`(예: `timer-web.web.BDM`) 설치 시도 | 단순 빨간 원문(`FormatException: ...`) 대신 **진단 카드** 표시:<br>• **원인**: 평문 JSON 형식의 `.web.BDM` 패키지(ZIP 아카이브 필요)<br>• **해결 방법**: 1) ZIP 기반 `.web.BDM` 재패키징 2) 외부 웹 앱 URL은 `[URL 설치]` 탭 사용 3) 기존 모듈 안전 유지<br>• **`오류 복사`** 버튼 동작 | `bodock_thirdparty_error_card` 노출, 카탈로그 오류 다이얼로그 문구도 `[서드파티 설치] → [서드파티 모듈 설치] → [URL 설치]`로 일치 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 3. 시간표 (TimetableDock) 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **컴시간 최우선 → NEIS 폴백** | 1. 컴시간 지원 학교 설정 후 시간표 새로고침<br>2. 컴시간 미지원 학교 또는 컴시간 프록시 차단/실패 상태에서 새로고침 | 1. 컴시간 데이터 최우선 로드<br>2. 실패/미지원 시 크래시 없이 자동으로 **NEIS 연동** 폴백 | 소스 배지(`컴시간` / `NEIS 연동`) 확인, 네트워크 오류 시 재시도 안내 | `[ ] PASS`<br>`[ ] FAIL` |
| **과목 구분 정확도 (예: `수2`)** | 선택과목/동시수업이 있는 학급(예: `수2`, `화1` 등)의 요일·교시 표시 확인 | 과목명이 숫자 코드(예: `39`)나 빈칸으로 깨지지 않고 실제 과목명(`수2` 등)과 교사 약칭이 정확히 표시 | 교시별 셀 텍스트에 숫자 코드 노출 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **주 오프셋 이동** | 시간표 상단 이전 주 / 다음 주 이동 버튼 클릭 | 선택한 주(`offset`) 기준 시간표가 정확히 갱신되고, 캐시가 다른 주와 섞이지 않음 | 날짜 헤더·요일·교시 일관성 확인 | `[ ] PASS`<br>`[ ] FAIL` |
| **공휴일 / 주말 / 전체 공강일 빈 상태** | 주말 또는 공휴일·전체 공강일 날짜로 이동 | 무한 로딩이나 빈 흰 화면 대신 명확한 빈 상태 안내 표시 | `오늘 시간표 (주말)`, `N교시 공강`, 또는 *"주말·공휴일이거나 아직 학교 시간표가 등록되지 않았습니다."* 문구 표시 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 4. Bento 15×9 홈 그리드 레이아웃 검증

> 기본 15×9 그리드(총 135셀) 배치 기준:
> - **Row 0~2**: `ClockDock` **6×3** `(0,0)` (18셀) · `TaskDock` **5×3** `(6,0)` (15셀) · `CloudDock` **4×3** `(11,0)` (12셀)
> - **Row 3~8**: **`TimetableDock` 8×6 `(0,3)` (48셀)** · `EatDock` **7×6** `(8,3)` (42셀)
> - **합계**: `18 + 15 + 12 + 48 + 42 = 135 / 135셀`, **겹침(중복) 0셀**

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **클린 설치 Bento 15×9** | 초기화 상태에서 OOBE 완료 후 홈 화면 진입 | 위 5개 위젯이 정확한 좌표·크기로 135/135셀 빈틈·겹침 없이 배치 (`TimetableDock` 누락 없음) | 5개 위젯 모두 렌더링, 우측/하단 여백 깨짐 없음 | `[ ] PASS`<br>`[ ] FAIL` |
| **업그레이드 Bento 15×9** | 기존 R35/R36 데이터 유지 상태에서 R37/R38 앱 실행 | 기존 사용자 데이터 보존 + `timetable` 시스템 서비스 자동 등록으로 `TimetableDock` 정상 표시 | 업그레이드 직후 홈 화면에 시간표 위젯 정상 로드 | `[ ] PASS`<br>`[ ] FAIL` |
| **텍스트 잘림 없음 (200% DPI / 1080p)** | Windows 200% 배율(`1368×912`) 및 `1920×1080`에서 5개 위젯 모두 육안 확인 | 시계·할 일·클라우드·시간표(최대 10교시)·급식 텍스트 잘림·겹침 없음 | 폰트 스케일링 정상, Overflow 경고 0건 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 5. TBP 핫스팟 및 서브모달 입력 잠금 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **우클릭 핫스팟 생성·유지·재시작 영속성** | 1. TBP 뷰어에서 우클릭 → 핫스팟 2개 생성<br>2. 뷰어 닫기 → 다시 열기<br>3. 앱 완전 종료 후 재실행 → TBP 열기 | 생성 직후·재오픈·앱 재시작 후 모두 2개 핫스팟 좌표/제목/링크 100% 유지 | 핀 개수=2, 클릭 시 정상 열림 | `[ ] PASS`<br>`[ ] FAIL` |
| **서브모달 중 배경 입력 차단 및 Esc 해제** | 1. TBP 뷰어에서 우클릭 → 핫스팟 추가 모달 열기<br>2. 모달이 열린 상태에서 키보드 방향키/단축키 입력 및 배경 클릭 시도<br>3. `Esc` 키 누름 | • 모달 열림 중(`_subModalOpenCount > 0`) 배경 페이지 넘김·웹뷰 JS 이벤트·배경 팝업 닫기 차단<br>• `Esc` 1회 입력 시 **서브모달만 깔끔하게 닫히고** TBP 뷰어는 유지되며 배경 입력 복구 | 모달 열림 중 페이지 이동 0건, `Esc` 후 TBP 뷰어 유지 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 6. 랜딩 페이지 (`#downloads` · `#sdk-guide`) 및 `Bodock` 브랜딩 통일

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **랜딩 `#downloads` 섹션** | 랜딩 페이지(`hosting/bodock/index.html`)에서 `#downloads` 섹션 스크롤 | Windows(`BoDock-Install.exe`), Android(`bodock-launcher-android.apk`), Web(`fast.bodock.753210.xyz` / `bodock-standalone-web.zip`), macOS(`bodock-launcher-macos.zip`, ad-hoc 안내) 4종 카드 정상 표시 | 깨진 링크·누락 플랫폼 없음, 삭제된 `교사 웹 콘솔` 링크 미노출 | `[ ] PASS`<br>`[ ] FAIL` |
| **랜딩 `#sdk-guide` 섹션** | `#sdk-guide` 섹션에서 `+ 확장(SDK) 추가` 안내 확인 → **`SDK URL 복사`** 버튼(`#copySdkUrlBtn`) 클릭 | `https://github.com/hiJiwho/bodock-sdk` 클립보드 복사 + `복사됨 ✓` 상태 표시(`#copySdkUrlStatus`) | 붙여넣기 시 정확한 URL 출력 *(단, 원격 저장소 404 여부는 아래 아침 확인 표 참조)* | `[ ] PASS`<br>`[ ] FAIL` |
| **브랜딩 `Bodock` 통일** | 앱 타이틀바·스토어 헤더(`Bodock 스토어`)·OOBE·호스팅 페이지(`bodock`, `bodock-login`, `clouddock`, `install`, `codock`, `bdo`) 육안 확인 | 사용자 눈에 보이는 모든 제목·본문·라벨이 **`Bodock`**으로 통일 (`Bo-dock` 잔여 0건)<br>*(내부 exe/설치 폴더 `Bo-dock.exe`, `%APPDATA%\com.launcher3\Bo-dock` 등은 호환성 유지)* | 화면 표기 `Bodock` 일관성 확인 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 7. 아침 확인 필요 항목 (PASS 전제조건 · 차단 사유)

아래 4개 항목은 **저장소 외부 설정(시크릿·원격 저장소) 또는 금지 파일(`.github/workflows/deploy-web.yml`)**과 연관되어 있어 R38 코드 변경만으로 자동 해소되지 않습니다. 오전 리뷰 전/중 승인 및 조치가 필요합니다.

| 항목 | 현재 상태 / 차단 사유 | 리뷰 영향 (PASS 전제조건) | 권장 조치 (아침 승인 후) |
| --- | --- | --- | --- |
| **1. `.github/workflows/deploy-web.yml`** | R35에서 삭제된 `apps/bodock_teacher_web` 및 `hosting/boteach` 타깃 참조가 남아 있어 **`Build & Deploy Web Sites` 워크플로우가 실패**함 *(R38 금지 파일 목록 포함으로 미수정)* | 웹 호스팅 자동 배포 파이프라인 차단 | 아침 승인 후 별도 PR에서 `deploy-web.yml` 내 `bodock_teacher_web` / `boteach` 빌드·업로드·배포 타깃 제거 |
| **2. `hiJiwho/bodock-sdk` 원격 저장소** | 랜딩 `#sdk-guide`가 `https://github.com/hiJiwho/bodock-sdk`를 안내하나, 해당 GitHub 저장소가 미생성/비공개 상태이면 클릭 시 **404** 발생 *(로컬 소스는 `sdk/bodock-sdk/` 및 `hosting/bodock/sdk/`에 존재)* | `#sdk-guide` 외부 링크 접근 시 404 | `hiJiwho/bodock-sdk` 공개 저장소 생성 및 `sdk/bodock-sdk/` 미러 푸시(또는 랜딩 URL을 모노레포 경로로 조정) |
| **3. `hiJiwho/Bodock-store` 원격 레지스트리** | 원격 `https://hijiwho.github.io/Bodock-store/registry.json`은 **37개** 구버전 카탈로그(2026-12-20 기준)인 반면, 앱/호스팅 번들 카탈로그(`hosting/bodock/store/registry.json`)는 R36/R38 반영 **32개**로 불일치 | 원격 폴백 시 구버전 `Bo-dock` 표기·세컨드파티 미분리 카탈로그가 노출될 수 있음 | `hiJiwho/Bodock-store`의 `registry.json`을 최신 `hosting/bodock/store/registry.json`(32개, `Bodock` 통일)으로 동기화 |
| **4. `jiwhosboardest` Firebase 배포 시크릿** | GitHub Secrets에 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 미설정 → `jiwhosboardest` 대상 호스팅(`bodock`, `bodock-login`, `clouddock`, `bdo`, `bdm`, `bodock-admin`) 라이브 미배포로 **`bodock-login` 구버전이 서빙**될 수 있음 | 라이브 URL로 8단계 E2E 테스트 시 팝업 전용 OAuth·`Bodock` 브랜딩이 구버전으로 보일 수 있음 | GitHub 저장소 Secrets에 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 후 `deploy-web.yml` 수정 PR 머지 및 라이브 배포 실행 |
