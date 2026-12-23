# notifly_sdk (iOS)

![Generic badge](https://img.shields.io/badge/pod-2.0.0-green.svg)
![Generic badge](https://img.shields.io/badge/platform-ios-blue.svg)
![Generic badge](https://img.shields.io/badge/ios-15.0+-blue.svg)

## 요구사항

- iOS 15.0+
- Xcode 15.0+
- Swift 5.0+

## 앱에서 Notifly SDK 사용하기
[Notifly 개발자 문서](https://docs.notifly.tech/ko/developer-guide/client-sdk/ios-sdk)를 참고해주세요.

## App Group과 기존 앱 업데이트

메인 앱에서 사용자 식별, 이벤트 기록, 푸시 클릭 추적, 인앱 메시지를 사용하려면 기존 초기화 코드만 있으면 됩니다. 식별자는 앱의 기본 Keychain에 저장합니다. 고객사가 Keychain Sharing을 사용하면 기본 그룹은 해당 설정을 따릅니다.

알림 서비스 확장에서 `push_delivered`를 기록하려면 앱과 확장에 같은 `group.notifly.<username>` App Group을 추가하고 프로젝트 ID, username, SDK 버전을 일치시키세요. 확장은 메인 앱이 현재 빌드에서 저장한 사본을 읽습니다. 앱 업데이트 후 첫 실행 전이거나, 사본을 읽을 수 없거나, 알림 대상이 현재 사용자와 다르면 수신 추적을 건너뜁니다. 본문과 첨부 파일 처리는 계속됩니다.

기존 앱에서는 **App Group 설정을 그대로 둔 채 SDK를 먼저 업데이트**하세요.

- 2.9.0~2.13.0은 기존 공유 Keychain, 2.8.4는 읽을 수 있는 기존 프로젝트 설정과 기기 ID에서 이전합니다. 앱이 처음 식별자를 불러올 때 로컬 저장과 재조회를 마쳐야 이전이 완료됩니다.
- 이전이 끝난 기기에서는 이후 그룹을 추가하거나 제거해도 로컬 계정과 로그아웃 상태를 유지합니다. 그룹을 다시 추가하면 현재 상태로 사본을 갱신합니다.
- 그룹 변경과 SDK 업데이트를 동시에 하거나 사용자가 중간 버전을 실행하지 않으면 기존 저장소에 접근하지 못할 수 있습니다. 이 경우 익명으로 시작하며, 앱에서 로그인 상태를 확인한 뒤 기존 `Notifly.setUserId(userId:)`로 다시 연결할 수 있습니다. 과거 기기 ID와 익명 이력은 복구되지 않을 수 있습니다.
- 여러 앱이 같은 그룹과 프로젝트를 쓰면 기존 공유 레코드에는 앱 구분 정보가 없습니다. 새 버전은 다른 앱이 게시한 사본을 덮어쓰지 않습니다. 구버전으로 되돌리면 오래된 공유 상태를 읽을 수 있습니다.

### GitHub에서 CocoaPods로 설치하기

앱 타겟에 GitHub 저장소의 SDK를 선언하면 Core도 함께 설치됩니다. Notification Service Extension을
사용하는 경우 확장 타겟에 Push Extension Pod를 추가합니다.

```ruby
notifly_repo = 'https://github.com/team-michael/notifly-ios-sdk.git'
notifly_tag = '<릴리스 태그>'

target 'MyApp' do
  use_frameworks! :linkage => :static
  pod 'notifly_sdk', :git => notifly_repo, :tag => notifly_tag
end

target 'NotificationService' do
  use_frameworks! :linkage => :static
  pod 'notifly_sdk_push_extension', :git => notifly_repo, :tag => notifly_tag
end
```

`notifly_tag`에는 위 설치 방식을 지원하는 릴리스 태그를 입력합니다. 앱과 푸시 확장은
이 태그로 같은 SDK 버전을 설치합니다.
기존 Podfile에 `notifly_core`를 직접 선언했다면 새 SDK로 전환할 때 해당 줄을 제거합니다.

## 테스트 앱 실행

`NotiflyExample/NotiflyTestApp.xcodeproj`를 열고 `NotiflyTestApp` scheme을 실행합니다.
앱과 알림 확장은 저장소 루트의 로컬 Swift Package에서 `notifly_sdk` product를 사용하므로,
SDK 소스 수정사항이 앱 빌드에 바로 반영됩니다. Swift에서는 `import notifly_sdk`로 가져옵니다.

`NotiflyCore`는 `Package.swift`가 관리합니다. `build/NotiflyCore.xcframework`가 있으면 로컬
바이너리를 사용하고, 없으면 지정된 릴리스 바이너리를 다운로드합니다. Core 소스를 수정했다면
`./scripts/build_kmp_core_xcframework.sh`로 로컬 바이너리를 다시 빌드합니다.

## SDK 단위 테스트

테스트는 `Tests/NotiflySDKTests`에 있으며, `Package.swift`의 `NotiflySDKTests` 타겟으로
등록되어 있습니다. Xcode에서 루트의 `Package.swift`를 열고 `notifly_sdk-Package` scheme과
iOS 시뮬레이터를 선택해 테스트합니다.

터미널에서는 저장소 루트에서 실행합니다. `SIMULATOR_ID`에는 `xcrun simctl list devices available`에
표시되는 iPhone 시뮬레이터의 UUID를 지정합니다.

```sh
xcodebuild test \
  -scheme notifly_sdk-Package \
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
  -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=NO
```

SDK가 UIKit과 WebKit을 사용하므로 iOS 시뮬레이터에서 테스트합니다.
