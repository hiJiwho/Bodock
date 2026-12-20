# 전용실 · 학급 공지 KV 스키마 (v1 → v2)

## 저장 위치
- **Storage**: 로컬 KV (`BodockSyscalls.kvGet` / `kvSet`, `SharedPreferences`)
- **Namespace**: `sys-school`
- **Key**: `special_room_notices_<roomId|default>`
  - 전용실 모드(`roomId` 설정 시): `special_room_notices_<roomId>`
  - 기본/학급 모드(`roomId` 미설정 시): `special_room_notices_default`
- **RTDB 보안 규칙**: 변경 없음 (`database.rules.json` 무인증 쓰기 정책 미수정).

## 스키마 변경 내역 (v1 → v2)

### v1 (레거시)
```json
[
  {
    "text": "3교시 음악실 악보 지참",
    "sender": "전용실 관리자",
    "time": "09:10"
  }
]
```

### v2 (구조화, `BodockRoomNotice`)
```json
[
  {
    "id": "notice-1766200000000-1",
    "title": "3교시 음악실 준비물 안내",
    "content": "악보와 리코더를 반드시 지참하세요",
    "text": "3교시 음악실 준비물 안내 — 악보와 리코더를 반드시 지참하세요",
    "target": "2학년 전체",
    "period": "12/20~12/22",
    "sender": "김교사",
    "time": "09:10",
    "createdAt": "2026-12-20T09:10:00.000",
    "updatedAt": "2026-12-20T09:15:00.000",
    "schemaVersion": 2
  }
]
```

## 하위 호환 및 마이그레이션 정책
1. **읽기 호환 (`BodockRoomNotice.fromDynamic` / `parseList`)**:
   - 기존 v1 객체(`{text, sender, time}`) 및 단일 문자열 항목을 에러 없이 파싱합니다.
   - `id`가 없는 레거시 항목은 결정적 fallback ID(`legacy-<index>-<hash>`)를 부여합니다.
2. **쓰기 호환 (`BodockRoomNotice.toJson`)**:
   - 항상 `text` 필드(`title — content` 또는 단일 본문)를 함께 직렬화하여, `text`만 참조하는 기존 소비처(`bodock_class_shell.dart` 등)와 완전히 호환됩니다.
   - 기존 학급 공지(제목·대상·기간 미입력)는 `title: ""`, `content: "<내용>"`, `text: "<내용>"`으로 저장되어 기존 동작을 그대로 유지합니다.
3. **실시간 갱신**:
   - `BodockSyscalls.kvSet` / `kvRemove` 호출 시 `BodockSyscalls.kvChanges` 브로드캐스트 스트림이 발행되어 TeacherHub 통계 배지 및 전용실 공지 목록이 실시간 갱신됩니다.
