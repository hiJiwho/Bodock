# Bodock 사용자 전체 리뷰 실행 가이드 (2026-12-26 오전 09:00 / 10:00 / 11:00 KST)

> 본 문서는 2026-12-26 오전 사용자 전체 리뷰에서 **그대로 따라 하며 PASS / FAIL을 기록**할 수 있도록 작성된 실행형 점검 가이드입니다. 비밀값·비밀번호·개인 토큰은 포함하지 않습니다.

---

## 0. 리뷰 전제 조건

| 항목 | 확인 기준 | 비고 |
| --- | --- | --- |
| **기준 커밋** | **R45 `main@4df11060`** (PR #348 머지 완료)<br>+ **R46 심층 교차 감사 및 SDK·루프백 보안 수정 PR** (`fix/round46-deep-audit-sdk-loopback`, 머지 승인 대기) | Sp10 R42 실기 확인(`R4-01`·`R2-04` 14개 `.sys.BDM`/22키·`S3-01` 135/135 PASS) 반영 + R43 전 바이너리 다운로드 호출처 `Accept-Encoding: identity`/gzip/매직바이트 가드, `mod-randomdock` SSoT 정합·삭제 톰스톤, SafePrefs 멱등성/조상 심볼릭 링크/OOBE 프로필 딥머지, `BodockAbSlotStore` `.bak` 복구, TBP LRU 32/dHash cleanup, CP949/KST 경계, RTDB 세대 가드, 인스톨러 유예 종료·원자적 스왑 보강 기준 |
| **실행 산출물** | GitHub Releases (`hiJiwho/Bodock` · `hiJiwho/Bodock-releases` `latest` 태그):<br>• Windows 온라인 인스톨러: `BoDock-Install.exe` / `BoDock-Online-Installer.exe`<br>• Windows 포터블: `bodock-launcher-windows.zip` (내부 `launcher3_app.exe`), `bodock-standalone-windows.zip`<br>• Android: `bodock-launcher-android.apk`<br>• Standalone Web: `https://fast.bodock.753210.xyz/` 또는 `bodock-standalone-web.zip`<br>• macOS: `bodock-launcher-macos.zip`, `BoDock-Online-Installer-macOS.zip` *(ad-hoc 서명 안내 확인; `release-manifest.json` 미포함 구빌드 `2026-12-25 19:05 UTC` 여부 확인)*<br>• 무결성 메타: `release-manifest.json`, `SHA256SUMS.txt` | `2026-12-26 08:55 KST` 기준 `release-manifest.json`은 R37(`8b310c82`, `08:06 KST`)이며 R38 `main` `build.yml` 실행(`51865810035`) 완료 후 최신화됨 |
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

## 2. Bodock 스토어 및 서드파티 BDM 진단 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **단일 노출 (중복 0)** | 스토어 홈 진입 → 상단 **빠른 탐색** 칩/선반과 하단 전체 목록 비교 | 빠른 탐색에 노출된 모듈이 하단 목록에 중복 카드(2중 노출)로 나타나지 않음 | 동일 모듈명/ID 카드 개수 = 1 (`quickExplorePool` 분리) | `[ ] PASS`<br>`[ ] FAIL` |
| **세컨드파티 권한 안내** | 세컨드파티(2nd-party) 모듈 카드 선택 → 설치 클릭 | **권한 요청 확인** 모달이 열리고, 각 권한의 한글 설명과 `허용 후 설치` 버튼 표시 | 모달 제목 `권한 요청 확인`, 권한 항목별 설명 줄바꿈 정상 | `[ ] PASS`<br>`[ ] FAIL` |
| **시스템 모듈 배지** | 스토어에서 시스템 필터(`시스템`) 선택 | 핵심 시스템 모듈(시간표·판서·TBP·메시징 등)이 **`최신 · 시스템`** 배지로 표시되며 **`[설치]` 버튼 없음** | 시스템 카드 우측 `최신 · 시스템` 표시, `미설치` 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **200% DPI & 좁은 창 반응형** | 1. Windows 200% 배율(논리 `1368×912`)에서 스토어 탐색<br>2. 창 폭을 `< 560px`로 축소 | 헤더 버튼·검색바·빠른 탐색 선반·모듈 카드 텍스트 잘림(overflow) 없음 | 노란/검정 Overflow 경고 바 0건, 좁은 폭에서 `서드파티 설치` 아이콘 툴팁 정상 | `[ ] PASS`<br>`[ ] FAIL` |
| **R38 반영: 서드파티 평문 JSON `.web.BDM` 설치 실패 안내** | 1. 스토어 상단 **`서드파티 설치`** 버튼 클릭 → `서드파티 모듈 설치` 다이얼로그 열기<br>2. **URL 설치** 탭 또는 **로컬 `.web.BDM` 파일** 탭에서 평문 JSON으로 된 `*.web.BDM` 설치 시도 | 단순 원문(`FormatException: ...`) 대신 **진단 카드** 표시:<br>• **원인**: 평문 JSON 형식의 `.web.BDM` 패키지(ZIP 아카이브 필요)<br>• **해결 방법**: 1) ZIP 기반 `.web.BDM` 재패키징 2) 외부 웹 앱 URL은 `[URL 설치]` 탭 사용 3) 기존 모듈 안전 유지<br>• **`오류 복사`** 버튼 동작 | `bodock_thirdparty_error_card` 노출, 카탈로그 오류 다이얼로그 문구도 `[서드파티 설치] → [서드파티 모듈 설치] → [URL 설치]`로 일치 | `[ ] PASS`<br>`[ ] FAIL` |
| **R39~R41 보강 (R2-04/R2-06): 시스템 모듈 단일 진실 원천·탭 입력 격리·입력 검증 카드** | 1. **R2-04**: 클린 OOBE 직후 스토어 `업데이트 · 시스템 모듈` 탭 확인 및 `.tbp` 열기<br>2. **R2-06**: `로컬 .web.BDM 파일` 탭에 경로 입력 후 `URL 설치` 탭 전환 및 잘못된 URL 제출<br>3. 로그인 HTML·404 URL·64MB 초과 URL·신규 권한 추가 업데이트 시도 | • `webview.sys.BDM`이 `abStore`에 자동 설치되며, 미설치 시 `최신 · 시스템` 대신 `설치`로 정확히 표시되고 `.tbp` 열기 오류 0건<br>• 로컬 경로와 URL 입력란이 완전 분리되고, 잘못된 URL 제출 시 `Invalid argument(s):` 원문 없이 **전용 입력 검증 카드**(앰버)로 표시<br>• 대용량/HTML/비-HTTP(S) 스킴 차단 및 권한 추가 업데이트 재확인 정상 동작 | `webview.sys.BDM` 슬롯 정상, `bodock_thirdparty_validation_error_card` 노출, 원시 예외 접두어 0건 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 3. 클라우드 메모 (CloudNotesPanel · `cloud_notes` RTDB) 검증 — R38~R41 보강

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **R39 신규: 연속 저장 후 즉시 화면 이탈(unmount) 데이터 무손실** | 교사 클라우드 메모에서 메모 2건을 빠르게 연속 저장한 직후 다른 탭/화면으로 즉시 이동했다가 다시 복귀 | 첫 저장 진행 중 대기열에 쌓인 두 번째 메모까지 로컬(`SharedPreferences`)과 RTDB(`cloud_notes/$room_key`)에 유실 없이 반영 | 복귀 시 2건 모두 목록에 유지 | `[ ] PASS`<br>`[ ] FAIL` |
| **R39 신규: 로드 실패 후 재시도 버튼 반복 동작** | 오프라인/네트워크 차단 상태에서 클라우드 메모 진입 → 오류 배너 **`다시 시도`** 클릭(연속 2회) → 네트워크 복구 후 **`다시 시도`** 클릭 | 첫 로드 재시도가 다시 실패해도 `다시 시도` 버튼이 영구 비활성화되지 않고 계속 클릭 가능하며, 네트워크 복구 시 정상 동기화 | `cloud_notes_retry_button` 비활성 고착 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **R39/R41 보강: 제목(200자)·본문(8000자) 한도, 원격 LWW 로컬 영속화 및 403/로그아웃 일관성** | 200자 초과 제목/8000자 초과 본문 입력, 원격 수정본 수신 후 오프라인 재진입, `sys-auth` 로그아웃 후 재로그인 확인 | 입력 한도 자동 제한·원격 LWW 병합 결과 `SharedPreferences` 즉시 영속화·HTTP 403 비적재(`queued: false`) 및 로그아웃 시 재로그인/큐 완전 초기화 | 403 오탐 배너 0건, 오프라인 재진입 시 원격 병합본 유지 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 4. 시간표 (TimetableDock) 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **컴시간 최우선 → NEIS 폴백 (R40/R41 교사/교육청/KST 경계 보강)** | 1. 컴시간 지원 학교 설정 후 학급·교사 시간표 새로고침 및 주 오프셋(`offset`) 이동<br>2. 컴시간 미지원 학교 또는 구 코드 만료/프록시 실패 상태에서 새로고침 | 1. 컴시간 데이터 최우선 로드(EUC-KR/CP949·`sep=100`·9교시+·교사 주 오프셋 정상 반영)<br>2. 구 코드 만료 시 재탐색 후 프로필 자동 갱신, 미지원 시 **NEIS 연동** 폴백<br>3. UTC 일요일 15:00Z(=KST 월요일 00:00) 경계 및 epoch-ms `updatedAt`에서도 주간 캐시 정확 만료 | 소스 배지(`컴시간` / `NEIS 연동`) 확인, KST 월요일 경계 주말 오판 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **과목 구분 정확도 (예: `수2`)** | 선택과목/동시수업이 있는 학급(예: `수2`, `화1` 등)의 요일·교시 표시 확인 | 과목명이 숫자 코드(예: `39`)나 빈칸으로 깨지지 않고 실제 과목명(`수2` 등)과 교사 약칭이 정확히 표시 | 교시별 셀 텍스트에 숫자 코드 노출 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **주 오프셋 이동** | 시간표 상단 이전 주 / 다음 주 이동 버튼 클릭 | 선택한 주(`offset`) 기준 시간표가 정확히 갱신되고, 캐시가 다른 주와 섞이지 않음 | 날짜 헤더·요일·교시 일관성 확인 | `[ ] PASS`<br>`[ ] FAIL` |
| **공휴일 / 주말 / 전체 공강일 빈 상태** | 주말 또는 공휴일·전체 공강일 날짜로 이동 | 무한 로딩이나 빈 흰 화면 대신 명확한 빈 상태 안내 표시 | `오늘 시간표 (주말)`, `N교시 공강`, 또는 *"주말·공휴일이거나 아직 학교 시간표가 등록되지 않았습니다."* 문구 표시 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 5. Bento 15×9 홈 그리드 레이아웃 및 모듈 영속성 검증

> 기본 15×9 그리드(총 135셀) 배치 기준:
> - **Row 0~2**: `ClockDock` **6×3** `(0,0)` (18셀) · `TaskDock` **5×3** `(6,0)` (15셀) · `CloudDock` **4×3** `(11,0)` (12셀)
> - **Row 3~8**: **`TimetableDock` 8×6 `(0,3)` (48셀)** · `EatDock` **7×6** `(8,3)` (42셀)
> - **합계**: `18 + 15 + 12 + 48 + 42 = 135 / 135셀`, **겹침(중복) 0셀**

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **클린 설치 Bento 15×9** | 초기화 상태에서 OOBE 완료 후 홈 화면 진입 | 위 5개 위젯이 정확한 좌표·크기로 135/135셀 빈틈·겹침 없이 배치 (`TimetableDock` 누락 없음) | 5개 위젯 모두 렌더링, 우측/하단 여백 깨짐 없음 | `[ ] PASS`<br>`[ ] FAIL` |
| **업그레이드 Bento 15×9** | 기존 R35/R36/R39/R42 데이터 유지 상태에서 **R42(`main@8609041f`)/R43** 앱 실행 | 기존 사용자 데이터 보존(`Bo-dock`↔`Bodock` 비파괴 양방향 세대 병합·손상 파일 `.corrupt-*` 격리·상위 디렉터리 심볼릭 링크 거부·멱등성 마커 포함) + 전 시스템/비네이티브 모듈 SSoT 자동 정합으로 `TimetableDock` 정상 표시 | 업그레이드 직후 홈 화면에 시간표 위젯 및 R39 설정·메모 100% 보존 | `[ ] PASS`<br>`[ ] FAIL` |
| **텍스트 잘림 없음 (200% DPI / 1080p)** | Windows 200% 배율(`1368×912`) 및 `1920×1080`에서 5개 위젯 모두 육안 확인 | 시계·할 일·클라우드·시간표(최대 10교시)·급식 텍스트 잘림·겹침 없음 | 폰트 스케일링 정상, Overflow 경고 0건 | `[ ] PASS`<br>`[ ] FAIL` |
| **R39/R40 보강: 서브윈도우 읽기 전용 불변식(디스크 포함) & 영속성 자동 복구** | 메인 창에서 시간표·모듈 유지 상태에서 독립 서브윈도우 실행 후 재시작 | 서브윈도우 로더가 전역 `SharedPreferences` 키 및 `bodock_modules`/`ab_slots` 디렉터리 생성을 수행하지 않으며, 네트워크 복구 시 보류된 설치 영속성이 자동 flush됨 | 메인 창 복귀 시 캐시·설치 목록 100% 보존 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 6. TBP 핫스팟 및 서브모달 입력 잠금 검증

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **우클릭 핫스팟 생성·유지·재시작 영속성** | 1. TBP 뷰어에서 우클릭 → 핫스팟 2개 생성<br>2. 뷰어 닫기 → 다시 열기<br>3. 앱 완전 종료 후 재실행 → TBP 열기 | 생성 직후·재오픈·앱 재시작 후 모두 2개 핫스팟 좌표/제목/링크 100% 유지 | 핀 개수=2, 클릭 시 정상 열림 | `[ ] PASS`<br>`[ ] FAIL` |
| **서브모달 중 배경 입력 차단 및 Esc 해제 (R41 보강)** | 1. TBP 뷰어에서 우클릭 컨텍스트 메뉴·북마크 다이얼로그·핫스팟 추가 모달을 각각 열기<br>2. 모달 열림 중 방향키/단축키 입력 및 배경 클릭 시도<br>3. `Esc` 키 누름 | • 모든 서브모달(컨텍스트 메뉴·북마크·핫스팟) 열림 중(`_subModalOpenCount > 0`) 배경 입력 차단<br>• `Esc` 1회 입력 시 **서브모달만 깔끔하게 닫히고** TBP 뷰어 유지, 핫스팟 저장 직렬화·중복 제거·`pageDhash64` 공백 해시 방지 정상 동작 | 모달 열림 중 페이지 이동 0건, `Esc` 후 TBP 뷰어 유지, `hs_0` 충돌 0건 | `[ ] PASS`<br>`[ ] FAIL` |

---

## 7. 랜딩 페이지 (`#downloads` · `#sdk-guide`) 및 `Bodock` 브랜딩 통일

| 점검 항목 | 실행 절차 | 기대 결과 | 확인할 화면 / 로그 | 판정 |
| --- | --- | --- | --- | --- |
| **랜딩 `#downloads` 섹션** | 랜딩 페이지(`hosting/bodock/index.html`)에서 `#downloads` 섹션 스크롤 | Windows(`BoDock-Install.exe`), Android(`bodock-launcher-android.apk`), Web(`fast.bodock.753210.xyz` / `bodock-standalone-web.zip`), macOS(`bodock-launcher-macos.zip`, ad-hoc 안내) 4종 카드 정상 표시 | 깨진 링크·누락 플랫폼 없음, 삭제된 `교사 웹 콘솔` 링크 미노출 | `[ ] PASS`<br>`[ ] FAIL` |
| **랜딩 `#sdk-guide` 섹션** | `#sdk-guide` 섹션에서 `+ 확장(SDK) 추가` 안내 확인 → **`SDK URL 복사`** 버튼(`#copySdkUrlBtn`) 클릭 | `https://github.com/hiJiwho/bodock-sdk` 클립보드 복사 + `복사됨 ✓` 상태 표시(`#copySdkUrlStatus`) | 붙여넣기 시 정확한 URL 출력 *(단, 원격 저장소 404 상태는 아래 아침 확인 표 참조)* | `[ ] PASS`<br>`[ ] FAIL` |
| **R38/R39 브랜딩 `Bodock` 통일** | 앱 타이틀바·스토어 헤더(`Bodock 스토어`)·OOBE·호스팅 페이지·데스크톱 인스톨러(`BoDock-Install.exe`, macOS 인스톨러) 창 제목 및 안내 문구 육안 확인 | 사용자 눈에 보이는 모든 UI 제목·본문·라벨·인스톨러 창 제목·GitHub 릴리스 제목이 **`Bodock`**으로 통일 (`Bo-dock` UI 노출 0건)<br>*(기능 식별자 `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `Bo-dock.app`, `%APPDATA%\com.launcher3\Bo-dock`, `URL:Bo-dock Protocol` 등은 하위 호환 보존)* | 화면 표기 `Bodock` 일관성 확인 | `[ ] PASS`<br>`[ ] FAIL` |
| **R40 실기 회귀 점검 (S3-01~S3-05)** | 1. **클린 설치 15×9 Bento (S3-01)**: 1페이지에 ClockDock(6×3)·TaskDock(5×3)·CloudDock(4×3)·TimetableDock(8×6)·EatDock(7×6) 5종 135/135 배치 및 페이지 1개만 생성 확인<br>2. **스토어 진입 및 Esc 닫기 (S3-02/S3-05)**: 앱 서랍 `Bodock 스토어` 클릭 → 새 작업표시줄 아이콘·화면 정지 없이 인앱 모달 정상 표시 후 `Esc` 1회로 닫힘 확인<br>3. **구빌드 업그레이드 OOBE 보존 (S3-03)**: 기존 `%APPDATA%\com.launcher3\Bo-dock\shared_preferences.json` 보유 PC에서 덮어쓰기 업그레이드 → OOBE STEP 1/3 미진입, 홈 직행 및 기존 데이터 100% 보존 확인<br>4. **Windows 앱 탭 (S3-04)**: 앱 서랍 "Windows 앱" 탭에 `Bo-dock`/`Bodock` 자기 자신 바로가기 미노출 확인 | 4개 항목 모두 정상 통과, 기능 식별자(`Bo-dock.exe`, `InstallDir='Bo-dock'`, `ProductName='Bo-dock'`) 100% 보존 | 1페이지 135/135, 스토어 프리즈 0건, OOBE 재진입 0건, `Bo-dock` 앱 탭 미노출 | `[ ] PASS`<br>`[ ] FAIL` |
| **R41 Sp10 실기 확정 회귀 점검 (R2-04 · R2-06)** | 1. **R2-04 (`webview.sys.BDM`)**: 클린 OOBE 완료 직후 `Kor2-1.tbp` 열기 및 `bodock_modules\ab_slots\ab_index.json`에 `webview` `.sys.BDM` 슬롯 등록 확인; 슬롯 누락 상태 시 스토어 `업데이트 · 시스템 모듈` 탭에서 `최신 · 시스템`이 아닌 `설치`로 표시되는지 확인<br>2. **R2-06 (서드파티 `.web.BDM` 다이얼로그)**: `로컬 .web.BDM 파일` 탭에 경로 입력 후 `URL 설치` 탭 전환 시 입력란이 비어 있는지 확인, 잘못된 URL 제출 시 `Invalid argument(s):` 없는 앰버 입력 검증 카드 표시 확인 | `Kor2-1.tbp` 즉시 정상 로드(`webview.sys.BDM` 미설치 오류 0건), 스토어 상태와 `abStore` 100% 일치, 탭 입력 격리 및 검증 카드 정상 표시 | `ab_index.json` `.sys.BDM` 슬롯 존재, `bodock_thirdparty_validation_error_card` 노출 | `[ ] PASS`<br>`[ ] FAIL` |
| **R44 Hv 1 실기 P1 앱 서랍 UX · 팝업 앵커 · 심층 보안 점검** | 1. **P1-A (느린 클릭 오발동 방지)**: `1680×945`(100% 배율)에서 앱 서랍(`AllAppsDrawer`) 열기 → 좌상단 `Bodock 스토어` 타일을 300~450ms 동안 천천히 클릭<br>2. **P1-A (의도적 롱프레스 & 드래그)**: 동일 타일을 500ms 이상 길게 누르기(컨텍스트 메뉴 열림), 500ms 후 16dp 이상 드래그(홈 화면 드래그 핸드오프)<br>3. **P1-B (팝업 앵커 & 뷰포트 클램프)**: 좌상단 타일(`~190, 213`) 및 우하단 타일에서 우클릭/롱프레스 실행<br>4. **A11y · 키보드 & 스토어 대비**: 타일 스크린리더 포커스/라벨 확인, 검색창 포커스 후 `Esc` 닫기, 스토어 오류/경고 배너·삭제 버튼 텍스트 가독성(WCAG AA) 확인 | • 300~450ms 느린 클릭 시 컨텍스트 메뉴가 아닌 **`Bodock 스토어`가 정상 실행**됨 (`kLongPressTimeout = 500ms`)<br>• 500ms 이상 롱프레스 시 메뉴 열림, 16dp 이상 드래그 시 홈 드래그로 전환(메뉴 미노출)<br>• 팝업이 화면 중앙으로 드리프트하지 않고 **클릭한 타일 바로 아래/옆(12px 뷰포트 마진 내)**에 정확히 고정·자동 플립됨<br>• `Esc` 1회로 서랍 닫힘, 스토어 경고/오류 배너 고대비 가독성 확보 | 느린 클릭 스토어 정상 실행, 좌상단 팝업 X/Y 드리프트 0건, `bodock_r44_drawer_ux_test.dart` 10/10 PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R42 Sp10 실기 PASS 확인 & R43 추가 회귀 점검** | 1. **Sp10 R42 실기 확정**: 클린 OOBE에서 **R4-01 PASS**(오류 0건), **R2-04 PASS**(`.sys.BDM` 14개, `ab_index.json` 22키, `webview` `enabled:true`), **S3-01 PASS**(1페이지 135/135)<br>2. **R43 `mod-randomdock` SSoT**: `mod-randomdock`은 네이티브 통합 모듈로 `ab_slots` 없이 동작하는 것이 정상이며, 미설치/삭제 시 스토어에서 설치됨으로 오보되지 않고 재시작 후 부활하지 않는지 확인<br>3. **R43 전 바이너리 다운로드 가드**: 스토어 `.web.BDM`/레거시 `.bodock`/커널 업데이트 다운로드 시 호스팅 gzip `text/html` 응답에서도 정상 설치 및 위조 HTML 차단 확인 | `mod-randomdock` 설치/삭제 상태와 스토어 표시 100% 일치, 의도적 삭제 후 재부활 0건, 전 바이너리 다운로드 경로 오류 0건 | `ab_index.json` 22키 정상, `bodock_uninstalled_modules_v1` 톰스톤 동작, R43 회귀 테스트 전량 PASS | `[x] R42 Sp10 PASS`<br>`[ ] R43 PASS` |
| **R45 심층 보안·위생 · 앱 서랍 캐시 · 홈 그리드 앵커 점검** | 1. **A1/A2 보안 위생**: 앱/커널 빈 `catch` 0건, 네이티브 WebView 외부 URL 이동 차단(`NavigationDecision.prevent`) 및 JS 브리지 nonce 검증 확인<br>2. **A3 앱 서랍 캐시**: 앱 재실행 후 앱 서랍 첫 오픈 시 20~30초 대기 없이 즉시 표시되는지 확인<br>3. **A4 홈 그리드 우클릭 앵커**: 홈 그리드 우하단 아이콘 우클릭 시 팝업이 아이콘 근처·화면 내에 배치되는지 확인<br>4. **A5/A7 안정성**: 비정상 학급 키·손상 루틴 프리셋·TBP 32페이지 LRU 및 셸 종료 시 누수/크래시 없음 확인 | 앱 서랍 캐시 즉시 표시, 홈 우하단 팝업 화면 내 앵커링, 외부 WebView 내비게이션 차단 및 회귀 0건 | `bodock_r45_deep_audit_test.dart`(9/9), `bodock_r45_class_audit_test.dart`(5/5), `test_local_bridge_and_static.py`(15/15) PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R46 SDK 빈 catch 4루트 가드 · 루프백 nonce/Sec-Fetch · WebView/위젯 보안 점검** | 1. **B1/B3 SDK 위생·권한**: 4개 `lib` 루트 빈 `catch` 0건 및 `DefaultBodockOsApi` 시스템 티어 강제 확인<br>2. **B2/B4 루프백 보안**: `os.loopbackStart`가 `/callback/<nonce>` URL 반환, 누락/오타 nonce·`Origin: null`·`Sec-Fetch-Site: cross-site`·변조 Host에 `403` 반환, 로컬 HTML 호스트 `?t=<nonce>` 검증 확인<br>3. **B5/B8 위젯·WebView**: `web_widget_card` 미연결 상태에서 가짜 OTP(`482917`) 미노출·복사 차단, `loadUrl` 위험 스킴 차단 및 Windows 슬롯 nonce 격리 확인 | 외부 웹사이트의 루프백 콜백 주입 차단, 가짜 OTP 미노출, 6개 테스트 파일 `pumpAndSettle(` 0건 마이그레이션 및 회귀 0건 | `bodock_r46_deep_audit_test.dart`(9/9), `bodock_r46_class_audit_test.dart`(2/2), `bodock_module_sdk_test.dart`(5/5), `installer_tests`(15/15) PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R47 W1~W4 P1 · `cloud-core` 표시명 통일 · 앱 서랍/수업 루틴 pill 히트테스트 점검** | 1. **W1~W4**: 손상 `.pen` JSON 복원·플로팅 창 리사이즈/드래그 위치 보존·HWP→PDF 변환 타임아웃·마이크 권한 거부 시 복구 배너 확인<br>2. **`cloud-core` 표시명**: 런처·앱 서랍·스토어·검색에서 `cloud-core`/`sys-cloud`가 `클라우드 코어`로 통일되는지 확인(`CloudDock`은 별도 유지)<br>3. **앱 서랍·수업 루틴 pill**: 하단 pill 중앙 및 상·하단 여백 탭, 닫힘 애니메이션 직후 탭 반응성 확인 | 손상 데이터 무크래시, 최초 드래그 위치 영속화, 마이크 거부/중단 후 버튼 정상 복구, `클라우드 코어` 표기 일관성, 두 pill 모두 즉시 반응 | `bodock_r47_deep_audit_test.dart`, `bodock_r47_class_audit_test.dart`, `home_routine_preset_button_test.dart` PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R48 S1~S7 실기·사이트 UX P1/P2 · Esc 포커스 트랩 · `cloud-core` 표시명 후속** | 1. **S1 EatDock 홈 위젯**: NEIS 데이터가 없는 날(주말·휴일) 홈 EatDock 위젯에 `785 Kcal`/`현미밥` 같은 더미가 뜨지 않고 `급식 정보가 없습니다`(또는 `다음 등원일`)가 표시되는지, 어제 캐시가 오늘로 보이지 않는지 확인<br>2. **S2 랜딩**: `bodock.753210.xyz` 상단 `모듈 스토어`가 스토어 페이지(`hijiwho.github.io/Bodock-store/`)로 열리고 버전 뱃지·Linux(준비 중) 안내가 보이는지<br>3. **S3 CloudDock**: `clouddock.753210.xyz` 허브·`/connect`가 `v0.9.7 (Beta)`로 표시되고 CTA 버튼에 `/connect?role=teacher` 경로 문자열이 없는지<br>4. **S4 문서**: `HOSTING.md`에서 `store`·`comcigan`·`timetable.753210.xyz`가 NXDOMAIN(삭제)으로 기재됐는지<br>5. **S5 로컬 .web.BDM**: 스토어 → `서드파티 설치` → `로컬 .web.BDM 파일` → `예시 경로 채우기`가 절대경로를 채우고 설치 시 `FileSystemException '/my-module.web.BDM'`이 사라졌는지<br>6. **S6 Esc**: 앱 서랍·수업 루틴·서드파티 다이얼로그를 연 **직후 클릭 없이** Esc 1회로 닫히는지(서드파티 다이얼로그는 다이얼로그만, Esc 한 번 더에 스토어 닫힘)<br>7. **S7 웹모듈**: `bodock.753210.xyz/web-modules/meal/`의 `학교 이름으로 찾기(NEIS)` 검색으로 코드가 자동 입력되는지, 쪽지 모듈 학교 코드 안내가 명확한지<br>8. **`cloud-core` 표시명**: 스토어에서 `cloud` 검색 시 `sys-rtdb`/`sys-drive` 카드도 `클라우드 코어`로 표시되는지 |
| **R49 X3~X6·X8·X12·X13 심층 감사 · 무음 catch 정리 · hosting 안전 여백/bdm 안내** | 1. **VideoDock**: 영상 2개를 연달아 재생하거나 앱을 바로 다시 열었을 때 최근 재생목록이 사라지지 않고(사용자 추가분 우선 병합) 제목이 100자를 넘지 않는지 확인<br>2. **SearchDock**: 최근 검색어 칩을 탭하면 커서가 끝에 놓이고, 긴 검색어(200자 초과)가 잘려 링크가 열리는지, 지우기가 동작하는지<br>3. **교실 인증(내부)**: 인증 응답이 비정상일 때 `lastAuthErrorCode = INVALID_RESPONSE`, 네트워크 오류는 `NETWORK_ERROR` 유지(로그에 `key=`/`auth=` 원문 미노출)<br>4. **급식 파서**: `현미밥(1.5)`·`돈육김치찌개（5, 6.10）`·`우유(200ml)`가 이름/알레르기 코드로 올바로 나뉘는지<br>5. **호스트 API**: 등록되지 않은 capability는 false, `file:`/`javascript:` 외부 열기 거부, L0 무응답은 `E_HOST_EMPTY_RESPONSE`<br>6. **폴더 이름 편집**: 40자 제한, 비우면 안내 문구 표시 후 닫을 때 원래 이름 유지, 내부 공백은 한 칸으로 축약<br>7. **hosting**: `bdm.753210.xyz` 루트가 빈 화면 대신 안내 패널(모듈 바로가기 7종)을 표시하고, `bodock.753210.xyz`·급식/쪽지 모듈·bdm이 모바일 노치(`viewport-fit=cover` + `safe-area-inset`)를 피하는지 | 재생목록 덮어쓰기 0건, 최근 검색어 유실 0건, 폴더 이름 40자 초과 0건, bdm 루트 빈 화면 0건, CSP 해시 57개 노드 테스트 PASS, `bodock_r49_deep_audit_test.dart`(40/40)·`bodock_r49_class_audit_test.dart`(5/5) PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R50 X14~X21 심층 감사 · 무음 catch 정리 · 위젯 상태 경쟁/KV 방어 · TBP Esc 브리지** | 1. **RandomDock 위젯**: 저장 상태의 `maxNumber`가 문자열이어도 기록이 로드되고, 뽑기를 누른 직후 저장분이 결과를 덮어쓰지 않는지 확인<br>2. **TBP 뷰어 Esc**: 한글 IME 조합 중 Esc는 조합만 취소하고 뷰어가 닫히지 않는지, Esc 1회로 닫히고 서브 모달 중에는 닫히지 않는지 확인<br>3. **스토어 오류 표시**: 레지스트리 실패·설치/제거 실패 문구에 토큰·이메일 같은 예외 원문이 그대로 노출되지 않는지 확인<br>4. **홈 화면**: 폴더 아이콘 더블 탭으로 다이얼로그가 겹치지 않고, Android 시스템 위젯 추가 실패 시 스낵바가 뜨는지 확인<br>5. **특별실 표시**: 잘못된 설정 값에서도 홈 위젯 특별실 pill이 일반 교실로 폴백하는지 확인<br>6. **로그**: `bodock_module_manager`·`integrated_module_view`·`class_shell`·`teacher_parity`에서 조용한 실패가 `[BodockModuleManager]`/`[BodockIntegratedModuleView]`/`[BodockClassShell]`/`[TeacherParity]` 로그로 남는지 확인 | 위젯 결과 덮어쓰기 0건, IME Esc 닫힘 0건, 오류 문구 원문 노출 0건, 폴더 중첩 0건, 새 빈 catch 0건, `bodock_r50_deep_audit_test.dart`(15/15)·`bodock_r50_class_audit_test.dart`(6/6) PASS | `[ ] PASS`<br>`[ ] FAIL` |
| **R51 X22~X29 심층 감사 · `cloud-core` 부제 결정성 · 비동기 stale 가드 · 저장값 타입 방어** | 1. **`cloud-core` 부제**: 스토어에서 `cloud` 검색 시 `클라우드 코어` 카드 부제가 라운드·기기와 무관하게 `Google Drive · RTDB 실시간 클라우드 동기화 코어` 하나로 고정되고 카드 위치가 바뀌지 않는지 확인<br>2. **TimeDock/RandomDock 저장 복원**: 저장값이 문자열이어도(구버전·손상 KV) 타이머/스톱워치·학생 명단이 초기화되지 않고 복원되는지 확인<br>3. **PenDock 첫 진입**: 판서 앱을 열자마자 바로 그린 획이 늦게 로드된 저장 슬롯으로 덮어써지지 않는지, 슬롯 저장/불러오기 실패가 `[BodockPenDockView]` 로그로 남는지 확인<br>4. **모듈 전환**: 위젯 모듈을 빠르게 바꿔 열 때 이전 모듈의 화면·오류가 새 모듈 위에 덮이지 않는지 확인<br>5. **OOBE 오류 문구**: 학교 조회·저장·시스템 모듈 다운로드 실패 문구에 예외 원문(토큰·URL)이 노출되지 않고 정리된 메시지만 보이는지 확인<br>6. **로그**: `bodock_module_manager`의 잔여 실패 경로(클라우드 OTP·RTDB·FCM·SSE·설치 스테이징 등)와 배경화면 동기화·캘린더 로드 실패가 sanitize된 `debugPrint` 로그로 남는지 확인 | 부제·카드 위치 변동 0건, 저장값 타입 오류로 인한 복원 유실 0건, 첫 입력 덮어쓰기 0건, 모듈 전환 stale 덮어쓰기 0건, 오류 문구 원문 노출 0건, 새 빈 catch 0건, `bodock_r51_deep_audit_test.dart`(19/19)·`bodock_r51_class_audit_test.dart`(3/3) PASS | `[ ] PASS`<br>`[ ] FAIL` |

---

## 8. 아침 확인 필요 항목 (PASS 전제조건 · 차단 사유)

아래 4개 항목은 **저장소 외부 설정(시크릿·원격 저장소) 또는 금지 파일(`.github/workflows/deploy-web.yml`, `firebase.json`, `.firebaserc`)**과 연관되어 있어 R40(`main@b123de18`)·R41 코드 변경만으로 자동 해소되지 않습니다. 오전 리뷰 전/중 승인 및 조치가 필요합니다.

| 항목 | 현재 상태 / 차단 사유 (2026-12-26 08:55 KST 확인) | 리뷰 영향 (PASS 전제조건) | 권장 조치 (아침 승인 후) |
| --- | --- | --- | --- |
| **1. `.github/workflows/deploy-web.yml`** | R35에서 삭제된 `apps/bodock_teacher_web` 및 `hosting/boteach` 참조가 남아 있어 **R35~R38 4회 연속 실패** (R38 run `51865810044`, 실패 스텝: `Build Bo-dock Teacher Web (teach.753210.xyz)`). `firebase.json:476-477` 및 `.firebaserc:35-36`에도 `boteach` 잔존 *(금지 파일 목록 포함으로 미수정)* | 웹 호스팅 자동 배포 파이프라인 차단 | 아침 승인 후 별도 PR에서 `deploy-web.yml`·`firebase.json`·`.firebaserc` 내 `bodock_teacher_web` / `boteach` 타깃 제거 |
| **2. `hiJiwho/bodock-sdk` 원격 저장소** | GitHub API 확인 결과 **`hiJiwho/bodock-sdk` 저장소 미존재(404)** *(로컬 소스는 `sdk/bodock-sdk/` 및 `hosting/bodock/sdk/`에 미러 동기화 상태로 존재)* | `#sdk-guide` 외부 링크 클릭 시 404 | `hiJiwho/bodock-sdk` 공개 저장소 생성 및 `sdk/bodock-sdk/` 미러 푸시(또는 랜딩 URL을 모노레포 경로로 조정) |
| **3. `hiJiwho/Bodock-store` 원격 레지스트리** | 원격 `https://hijiwho.github.io/Bodock-store/registry.json`은 **37개** 구버전 카탈로그(`pushedAt: 2026-12-20T11:51:58Z`)인 반면, 앱/호스팅 번들 카탈로그(`hosting/bodock/store/registry.json` · `hosting/bodock/registry.json`)는 R36/R38 반영 **32개**로 불일치 | 원격 폴백 시 구버전 `Bo-dock` 표기·세컨드파티 미분리 카탈로그가 노출될 수 있음 | `hiJiwho/Bodock-store`의 `registry.json`을 최신 `hosting/bodock/store/registry.json`(32개, `Bodock` 통일)으로 동기화 |
| **4. `jiwhosboardest` Firebase 배포 시크릿** | `gh secret list` 확인 결과 저장소 Secrets에 `BODOCK_FIREBASE_API_KEY`, `FIREBASE_SERVICE_ACCOUNT_BODOCK`, `RELEASE_REPO_TOKEN`만 등록되어 있고 **`FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 미설정** | `jiwhosboardest` 대상 호스팅(`bodock`, `bodock-login`, `clouddock`, `bdo`, `bdm`, `bodock-admin`) 라이브 미배포로 구버전 서빙 가능 | GitHub Secrets에 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 후 `deploy-web.yml` 수정 PR 머지 및 라이브 배포 실행 |
