# Edge PiP for macOS

Microsoft Edge, Google Chrome, Chromium, Brave에서 기본 화면 속 화면(PiP)을 열면 다른 데스크톱이나 전체 화면 앱으로 옮겨도 영상을 이어 볼 수 있습니다. 보조 앱은 브라우저가 재생 중인 PiP 창을 표시합니다.

## 사용 방식

- 일반 영상의 기본 PiP를 열면 모든 데스크톱과 전체 화면 앱에 같은 보조 창이 나타납니다. 브라우저의 원래 창은 화면 밖에서 영상 프레임을 공급합니다. 보조 창 크기를 바꾸면 원래 창 크기도 따라갑니다.
- PiP의 영상 영역을 클릭하면 재생과 일시정지가 전환됩니다.
- 포인터를 올리면 크기 조절, 닫기, 원래 탭으로 돌아가기가 가능합니다. 함께 제공되는 브라우저 확장을 사용하면 재생, 탐색, 음량 및 사이트가 지원하는 이전·다음 영상도 조절할 수 있습니다.
- PiP 창을 화면 가장자리 밖으로 일부 밀어 두면 그 위치에 머뭅니다. Spaces 전환으로 창이 사라지면 마지막으로 둔 위치에 복구됩니다.
- 전체 화면 앱 위에서 PiP를 화면 오른쪽 위 모서리로 끌면 메뉴 막대 여백 없이 화면의 오른쪽 위 4분의 1에 맞춰집니다.
- 티빙 등 보호 영상이 재생되는 동안에는 보조 앱이 화면 캡처를 멈추고 브라우저의 원래 PiP를 사용합니다. 마지막 보호 영상의 재생을 끝내면 일반 영상의 PiP 표시가 재개됩니다. 영상이나 소리를 파일에 저장하지 않습니다.

## 다운로드와 릴리스

Mac용 DMG는 Apple Silicon과 Intel을 지원합니다. [GitHub Releases](https://github.com/junoh-moon/edge-pip-macos/releases/latest)

1. DMG에서 **Edge PiP**를 열고 **설치**를 누르십시오. 기존 Edge PiP를 사용 중이라면 먼저 메뉴 막대에서 종료하십시오.
2. macOS가 요청하는 권한을 허용하고, 사용할 브라우저를 선택해 확장 설치 안내를 한 번 따르십시오. 메뉴 막대의 **브라우저 확장 설정…**에서 안내를 다시 열 수 있습니다.
   **폴더 표시 및 브라우저 열기**를 누르면 Finder가 확장 폴더를 보여 줍니다. 브라우저에서 개발자 모드를 켜고 **Load unpacked**를 누른 뒤, Finder의 **EdgePiPControls** 폴더를 선택 창으로 끌어넣으십시오.

GitHub 정식 릴리스는 기본적으로 임시 서명을 사용합니다. macOS가 앱 열기를 차단하면 Apple의 앱별 승인 안내를 확인하십시오. [macOS에서 앱 열기](https://support.apple.com/ko-kr/102445)

`main`에 앱, 확장, 리소스 또는 빌드 스크립트 변경이 올라오면 GitHub Actions가 DMG, 자동 업데이트용 앱 ZIP, 별도 확장 ZIP과 SHA-256 체크섬을 한 릴리스로 발행합니다. 버전은 앱 버전의 앞 두 숫자와 해당 커밋까지 `main`의 첫 번째 부모를 따라 센 커밋 수로 정합니다. 태그와 패키지 내부 버전이 일치합니다. 같은 커밋의 재실행은 기존 릴리스를 유지합니다.

```sh
python3 scripts/release-version.py
python3 scripts/package-release.py
./scripts/publish-release.sh
```

### 자동 업데이트

릴리스 DMG에서 설치한 앱은 실행 시와 이후 6시간마다 GitHub의 최신 안정 릴리스를 확인합니다. 새 버전이 기존 앱과 같은 서명 요구사항을 충족하면 PiP 종료 후 업데이트합니다. 서명이 달라 화면 기록과 손쉬운 사용 권한을 다시 승인해야 할 수 있으면 앱을 교체하기 전에 확인을 받습니다. v1.5.12 이하에서는 이 동작이 적용된 새 버전을 DMG로 한 번 설치하십시오.

Apple Developer ID 서명과 공증은 선택 사항입니다. 사용할 경우 GitHub Actions 비밀 변수 `EDGE_PIP_SIGNING_P12`(Base64로 인코딩한 P12), `EDGE_PIP_SIGNING_PASSWORD`, `EDGE_PIP_NOTARY_APPLE_ID`, `EDGE_PIP_NOTARY_PASSWORD`(앱 전용 암호), `EDGE_PIP_NOTARY_TEAM_ID`를 설정하십시오. [Apple의 코드 서명 요구사항](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

개인 Mac용으로 같은 키체인 인증서를 계속 쓰려면 릴리스 빌드에 `EDGE_PIP_SIGNING_SHA1`로 기존 인증서의 지문을 지정하십시오. 이렇게 설치한 앱은 GitHub 시험판도 확인하며, 패키지 검증 뒤 이 Mac의 같은 키로 서명하고 기존 요구사항과 일치할 때 교체합니다. 개인 키는 키체인에 보관됩니다.

앱의 안내로 설치한 확장 파일도 함께 갱신됩니다. 브라우저 재시작 또는 확장 새로고침 시 적용됩니다. 이전에 별도 ZIP으로 설치한 확장도 연결되며, 앱과 함께 갱신하려면 기존 확장을 제거한 뒤 앱의 **브라우저 확장 설정…**을 따르십시오.

Edge 추가 기능 스토어에 무료로 제출할 수 있습니다. 저장소의 Actions 변수 `EDGE_PIP_EDGE_STORE_ID`를 설정하면 앱에서 Edge 스토어 설치를 열 수 있습니다. Chrome·Chromium·Brave는 내장 확장으로 무료 설치할 수 있습니다. Chrome 웹 스토어에 따로 공개한 경우 `EDGE_PIP_CHROME_STORE_ID`를 설정하십시오. 한 브라우저에서 Edge PiP Controls는 한 개만 켜 두십시오. [Edge 제출 자료](docs/edge-addons.md)

## 빌드와 설치

macOS 15 이상과 Xcode 명령줄 도구가 필요합니다. 저장소 루트에서 실행하십시오.

```sh
./scripts/build.sh
```

1. 생성된 `build/Edge PiP.app`을 사용할 위치로 옮겨 실행하고 macOS에서 화면 기록과 손쉬운 사용을 허용하십시오.
2. 메뉴 막대에서 **브라우저 확장 설정…**을 선택하고 안내를 따르십시오.

기본 빌드는 임시 서명을 사용합니다. 빌드 사이에 권한을 유지하려면 키체인에 있는 동일한 코드 서명 인증서의 SHA-1 지문을 `EDGE_PIP_SIGNING_SHA1` 환경 변수에 설정한 뒤 빌드하십시오.

## 해상도와 창 복구 테스트

빌드한 뒤 다음 명령으로 테스트를 실행하십시오. 테스트 창을 확대하고 축소하면서 보조 창에 전달되는 프레임의 실제 픽셀 수와 축소 배율을 검사합니다. 이어서 보조 창을 화면 밖에 두고, 같은 영상이 표시 영역 안으로 돌아오는지 확인합니다.

```sh
xcrun swiftc -D CAPTURE_RESOLUTION_TEST Sources/*.swift Tests/CaptureResolution.swift -o build/test-resolution
./build/test-resolution
```

## 작업 이력

- **1.5.8** — Mission Control에서 같은 영상이 두 번 보이던 문제를 수정했습니다. 창을 펼치면 Edge의 미리보기 하나만 보이고, 돌아오면 기존 위치에서 PiP 재생이 이어집니다.
- **1.5.7** — 스와이프 뒤 보조 창이 이전 데스크톱에 남으면 현재 데스크톱에서 같은 영상과 조작 버튼을 다시 표시합니다. 전환 중에는 마지막 영상 프레임을 유지합니다.
- **1.5.6** — 현재 데스크톱에 보조 창이 표시된 것을 macOS에서 확인한 뒤 원래 창을 숨깁니다. 전체 화면 전환 뒤 보조 창을 복구할 수 없으면 원래 창을 화면 안으로 되돌립니다.

- **1.5** — 일반 영상은 모든 공간에서 보조 창 하나로 표시하고, 보호 영상은 Edge 기본 PiP로 자동 전환합니다. 보조 앱이 종료되면 원래 창이 화면 안으로 돌아옵니다.
- **1.4.1** — Edge 원래 PiP 창을 키우거나 배율이 다른 모니터로 옮길 때 캡처 해상도가 실제 픽셀 수를 따라가도록 수정했습니다. 보조 창도 현재 화면의 Retina 배율로 표시합니다.
- **1.4** — 기본 PiP의 데스크톱·전체 화면 전환, 창 크기와 재생 조작, 공간 전환 중 마지막 프레임 유지, 보호 영상 자동 감지와 캡처 중지·재개를 포함한 첫 공개 소스입니다.
