# 나의 가계부

Android 와 iOS 에서 함께 쓰는 가계부 앱이에요. Flutter 로 만들었고, 기록은 휴대폰 안(SQLite)에만 저장돼서 가입이나 인터넷 없이 동작해요.

## 기능

| 탭 | 하는 일 |
|---|---|
| 일일 | 날짜별로 묶은 내역, 하루 수입·지출 합계, 검색, 밀어서 삭제(되돌리기 가능) |
| 달력 | 날짜마다 수입·지출 표시, 날짜를 누르면 그날 내역 |
| 통계 | 분류별 도넛 차트와 순위, 하루 평균, 지난달 같은 기간과 비교, 월 예산과 남은 기간 동안 하루 쓸 수 있는 금액 |
| 자산 | 계좌별 잔액, 자산·부채·순자산, 계좌 추가·수정·삭제, 매월 반복 거래 목록, CSV 내보내기 |

- **+ 버튼**: 수입·지출·이체 입력. 금액에 쉼표가 자동으로 들어가요.
- **매월 반복**: 월세·구독료·급여처럼 매달 같은 날 들어가는 거래는 입력할 때 ‘매월 반복’을 켜면 앱을 열 때마다 자동으로 기록돼요. 31일처럼 그 달에 없는 날짜는 말일에 들어가요.
- 처음 실행하면 예시 데이터가 들어 있어요. 자산 탭의 ‘예시 지우고 새로 시작’으로 지울 수 있어요.
- 다크 모드, 한국어 날짜 선택기를 지원해요.

## 앱 파일 받기 (자동 빌드)

이 폴더를 GitHub 저장소에 올리면 `.github/workflows/build.yml` 이 자동으로 실행돼서

1. 코드 검사(`flutter analyze`)와 테스트 13개를 돌리고
2. **Android APK** (`gagyebu-android-apk`) 와
3. **서명 안 된 iOS 빌드** (`gagyebu-ios-unsigned`) 를 만들어요.

GitHub 저장소 → **Actions** 탭 → 가장 최근 실행 → 아래쪽 **Artifacts** 에서 받으면 돼요.

### Android 폰에 설치
APK 를 폰으로 옮겨 열면 설치돼요. 처음에는 ‘출처를 알 수 없는 앱 설치 허용’을 켜야 해요.

### iPhone 에 설치
iPhone 은 Apple 서명이 있어야만 설치돼요. 방법은 둘 중 하나예요.
- **Mac 이 있으면**: Xcode 로 `ios/Runner.xcworkspace` 를 열고 무료 Apple ID 로 서명해 내 iPhone 에 바로 설치 (7일마다 다시 설치 필요).
- **Apple Developer Program (연 $99)**: 서명 인증서를 GitHub Secrets 에 넣으면 TestFlight 로 자동 배포하도록 워크플로를 바꿀 수 있어요.

## 스토어에 올리려면
- **앱 ID 바꾸기**: 지금은 `kr.gagyebu.gagyebu` 예요. 내 도메인이나 이름으로 바꾸세요 (Android: `android/app/build.gradle.kts` 의 `applicationId`, iOS: Xcode 의 Bundle Identifier).
- **Google Play**: 업로드 키를 만들고 `flutter build appbundle` 로 만든 .aab 를 Play Console 에 올려요 (개발자 등록비 $25, 1회).
- **App Store**: Apple Developer Program 가입 후 Xcode 나 TestFlight 로 올려요.
- 두 스토어 모두 **개인정보처리방침 URL** 이 필요해요. 이 앱은 데이터를 밖으로 보내지 않으니 “기기 안에만 저장” 이라고 적으면 돼요.

## 직접 실행하기 (개발용)

```bash
flutter pub get
flutter test            # 테스트
flutter run             # 연결된 폰이나 에뮬레이터에서 실행
flutter build apk       # Android APK
```

Flutter 3.50 이상이 필요해요.

## 코드 구조

```
lib/
  main.dart                 앱 시작, 테마(초록 #00A862), 한국어 설정
  models/models.dart        거래·계좌·반복 거래·분류 정의
  data/store.dart           저장소 인터페이스 + 메모리 저장소(테스트·웹용)
  data/sqlite_store.dart    휴대폰 저장소 (SQLite)
  data/sample.dart          처음 실행할 때 넣는 예시 데이터
  state/ledger.dart         합계·잔액·통계 계산, 반복 거래, 내보내기
  ui/home.dart              상단 초록 띠, 하단 탭, 거래 한 줄
  ui/daily_view.dart        일일 탭
  ui/calendar_view.dart     달력 탭
  ui/stats_view.dart        통계 탭, 예산
  ui/assets_view.dart       자산 탭, 계좌 편집
  ui/entry_sheet.dart       내역 입력·수정 시트
test/
  ledger_test.dart          계산·반복·저장(SQLite) 테스트
  app_test.dart             화면 동작 테스트 (입력, 탭 이동, 삭제·되돌리기)
```

## 다음에 붙일 기능
- 앱 잠금 (PIN·지문·Face ID)
- 분류 직접 추가·편집
- 백업/복원 파일, 엑셀(.xlsx) 내보내기
- 홈 화면 위젯
- 여러 기기 동기화·가족 공유 (Supabase 또는 Firebase)
- Android 카드 결제 문자 자동 입력
