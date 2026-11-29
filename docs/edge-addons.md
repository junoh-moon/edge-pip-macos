# Microsoft Edge 추가 기능 제출

Microsoft Partner Center에서 Edge 확장 개발자로 등록하십시오. Microsoft Edge 프로그램은 등록비 없이 제출할 수 있습니다. [개발자 등록 안내](https://learn.microsoft.com/ko-kr/microsoft-edge/extensions-chromium/publish/create-dev-account)

## 제출 자료

- 패키지는 [최신 GitHub 릴리스](https://github.com/junoh-moon/edge-pip-macos/releases/latest)의 `Edge-PiP-Controls-*.zip`을 사용하십시오.
- 로고는 [icon128.png](../extension/icon128.png)를 제출하십시오.
- 개인정보처리방침에 [공개 URL](https://github.com/junoh-moon/edge-pip-macos/blob/main/PRIVACY.md)을 입력하십시오.
- 웹사이트에는 [Edge PiP 저장소](https://github.com/junoh-moon/edge-pip-macos)를 등록하십시오.
- 가격은 무료로 표시하십시오.

## 스토어 설명

Edge PiP Controls는 Microsoft Edge의 화면 속 화면 영상을 macOS의 Edge PiP 앱에서 이어 볼 수 있게 연결합니다. Edge에서 영상의 기본 PiP를 열면 다른 데스크톱이나 전체 화면 앱으로 이동해도 영상이 떠 있습니다. 보조 창에서 영상의 재생과 일시정지, 탐색, 음량을 조절하고 원래 탭으로 돌아갈 수 있습니다. 자막과 이전·다음 영상 조작은 사이트에서 지원하는 경우 사용할 수 있습니다. macOS 15 이상과 별도의 Edge PiP 앱이 필요합니다. 앱은 GitHub에서 무료로 받을 수 있으며 화면 기록과 손쉬운 사용 권한을 요청합니다.

## 권한 설명

- `nativeMessaging`은 같은 Mac에 있는 보조 앱과 PiP 재생 상태 및 조작 명령을 주고받는 데 씁니다.
- 사이트 접근 및 `scripting`은 영상 페이지와 포함된 프레임에서 PiP 및 보호 재생을 감지하고, 확장 설치 시 이미 열린 지원 페이지에도 연결하는 데 씁니다.

## 심사 노트

macOS 15 이상에서 GitHub 릴리스 DMG의 Edge PiP를 설치하고 요청하는 권한을 허용하십시오. 심사용 확장 ID는 보조 앱의 네이티브 호스트에 등록되어 있어야 합니다. 일반 영상을 재생해 Microsoft Edge의 기본 PiP를 켠 뒤, 보조 창에서 재생과 음량을 조절하고 다른 데스크톱에서 영상이 유지되는지 확인할 수 있습니다.

Partner Center가 확장 ID를 부여하면 저장소의 Actions 변수 `EDGE_PIP_EDGE_STORE_ID`에 등록하고 새 커밋으로 앱을 빌드하십시오. 심사자가 사용할 수 있도록 해당 빌드의 DMG 다운로드 링크를 심사 노트에 추가하십시오. 스토어에 공개되면 앱의 **브라우저 확장 설정…**에서 Edge 추가 기능 페이지를 열 수 있습니다. **폴더로 설치…**는 심사 기간에도 사용할 수 있습니다. [Microsoft 제출 안내](https://learn.microsoft.com/en-us/microsoft-edge/extensions/publish/publish-extension)

Edge에서 이미 압축 해제본이나 Chrome 웹 스토어 버전을 사용하는 경우 기존 버전을 계속 쓰거나, Edge 추가 기능 버전으로 옮긴 뒤 이전 확장을 끄십시오.
