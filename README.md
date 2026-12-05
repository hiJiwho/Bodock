# Bo-dock — Smart School Microkernel OS

> **런처는 동결(Layer 0), 기능과 서비스는 전부 무음 핫스왑(Layer 1A · Layer 1B · Layer 2)**  
> 공식 스토어 & 레지스트리: **[bodock.web.app](https://bodock.web.app)** · 단축 모듈 CDN: **[bdo.web.app](https://bdo.web.app)**

## 3계층 마이크로커널 아키텍처

```text
[Layer 0 · 동결 커널]  packages/bodock_kernel (Flutter + RFW + Syscalls 4종 + sys.ipc + 핫스왑 매니저)
  ├── apps/bodock_class   (교실 전자칠판 런처: AOSP Launcher3 엔진 · Android HOME · Windows 바탕화면 장악 · 사진 커스텀 · 서랍 구분)
  └── apps/bodock_tools   (교사·학생 개인 기기용: 모듈 스토어 · 설치 시 Android 핀 바로가기 / Windows .lnk 자동 생성)

[Layer 1A · 시스템 서비스]  https://github.com/hiJiwho/Bodock-sysmod
  └── sys-store · sys-auth (QR/6자리 Stegano OTP/OAuth) · sys-rtdb (Zero-Waste) · sys-drive · sys-neis

[Layer 1B · 퍼스트파티 RFW+JS]  https://github.com/hiJiwho/Bodock-firstmod
  └── mod-clock · mod-timetable · mod-meal · mod-assessment · mod-teacher · mod-student · mod-cloud · mod-board-tools · second-layer

[Layer 2 · 세컨드/서드파티 웹 모듈]  bdo.web.app/* (second-layer 위에서 안전하게 샌드박싱 실행)
  └── bdo.web.app/pdf-pen/ (PDF · 판서 뷰어) 및 외부 개발자 웹 모듈
```

## 모듈 개발 CLI (`tools/bodock_cli`)
```bash
# 새 모듈 생성
node tools/bodock_cli/bin/bodock.js init my-module --type=firstmod

# 모듈 패키징 (.bodock + SHA-256)
node tools/bodock_cli/bin/bodock.js pack-all ../Bodock-firstmod/modules --out=../Bodock-firstmod/dist

# 레지스트리 생성 (registry.json)
node tools/bodock_cli/bin/bodock.js registry ../Bodock-sysmod/dist ../Bodock-firstmod/dist \
  --base-url=https://bdo.web.app/modules --out=hosting/bodock/registry.json

# 로컬 핫-리로드 테스트 서버
node tools/bodock_cli/bin/bodock.js dev ../Bodock-firstmod/modules/mod-clock
```

## Firebase 호스팅 배포
```bash
firebase deploy --only hosting:bodock,hosting:bdo --project jiwhosboardest
```
