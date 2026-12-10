# 나의 가계부

가족이 함께 쓰는 가계부예요.
- **Android**: 앱(APK). 카드 결제·입금 알림과 문자를 **자동으로 인식**해서 기록해요.
- **iPhone**: 웹앱. Safari 에서 ‘홈 화면에 추가’하면 앱처럼 쓰고, Apple 개발자 등록($99)이나 재설치가 필요 없어요. 결제 문자를 **복사해 붙여 넣으면** 자동으로 칸이 채워져요.
- 두 폰의 기록은 **한 가계부로 실시간 동기화**돼요 (무료 Supabase 서버).

## 기능

| 탭 | 하는 일 |
|---|---|
| 일일 | 날짜별 내역, 검색, 밀어서 삭제(되돌리기), 누가 적었는지 표시 |
| 달력 | 날짜마다 수입·지출, 날짜를 누르면 그날 내역 |
| 통계 | 분류별 도넛 차트, 하루 평균, 지난달 같은 기간 대비, 월 예산과 하루 쓸 수 있는 금액 |
| 자산 | 가족 공유, 결제 알림 자동 인식(Android), 계좌별 잔액·순자산, 매월 반복 거래, CSV 내보내기 |

- **결제 알림 자동 인식 (Android)**: 신한·KB국민·롯데·우리·하나·NH농협 카드, 카카오뱅크·토스 알림. 같은 결제가 문자와 카드사 앱 알림으로 두 번 와도 한 번만 기록해요. ‘승인취소’ 문자가 오면 원래 결제를 지워요. 처음 보는 카드사면 계좌를 자동으로 만들고, 전에 같은 가게에 붙인 분류를 기억해요.
- **결제 문자로 입력 (iPhone·Android)**: + → ‘결제 문자로 입력’ → 붙여넣기.
- **매월 반복**: 월세·구독료·급여. 가족 폰 두 대에서 동시에 돌아도 한 번만 기록돼요.
- **오프라인**: 인터넷이 없어도 기록되고, 연결되면 자동으로 올라가요. 같은 내역을 둘이 고치면 나중에 고친 쪽이 남아요.

---

## 처음 설정하기 (한 번만, 약 20분)

### 1. 동기화 서버 만들기 (Supabase, 무료)
1. https://supabase.com 가입 → **New project** (이름: `gagyebu`, 지역: Seoul, 비밀번호는 아무거나 길게).
2. 왼쪽 **SQL Editor** → New query → 이 저장소의 `supabase/schema.sql` 내용을 통째로 붙여 넣고 **Run**.
3. **Authentication → Sign In / Providers → Email** 에서 **Confirm email 끄기** (가족끼리 쓰니 메일 인증 없이 바로 가입).
4. **Project Settings → API Keys** 에서 두 가지를 복사해 둬요.
   - Project URL (예: `https://abcd1234.supabase.co`)
   - **Publishable key** (`sb_publishable_...`). 앱에 들어가는 공개용 키라 노출돼도 괜찮아요. 데이터는 가족만 읽을 수 있게 서버 규칙으로 막혀 있어요. **secret key 는 절대 넣지 마세요.**

> 무료 플랜은 1주일 동안 아무도 안 쓰면 프로젝트가 잠들어요. 대시보드에서 ‘Restore’ 를 누르면 다시 깨어나요 (기록은 그대로).

### 2. GitHub 에 올리기 (자동 빌드·배포)
1. GitHub 에서 새 저장소 만들기 (예: `gagyebu`). 무료 계정에서 GitHub Pages(아이폰 웹앱)를 쓰려면 **Public** 이어야 해요. 코드에 비밀 정보는 없어요.
2. 이 폴더를 그 저장소에 올리기 (`main` 브랜치).
3. 저장소 **Settings → Secrets and variables → Actions → New repository secret** 으로 두 개 추가:
   `SUPABASE_URL`, `SUPABASE_KEY` (1-4 에서 복사한 값).
4. **Settings → Pages → Source: GitHub Actions** 선택.
5. **Actions** 탭에서 `build` 를 다시 실행(Re-run). 5~10분 뒤:
   - Android APK: `https://github.com/<아이디>/<저장소>/releases/latest`
   - 아이폰 웹앱: `https://<아이디>.github.io/<저장소>/`

### 3. Android 폰에 설치 (나)
1. 폰 브라우저로 Releases 주소를 열고 `gagyebu.apk` 를 눌러 받기 → 설치 (처음엔 ‘출처를 알 수 없는 앱 설치’ 허용).
2. 앱 → **자산** 탭 → **결제 알림 자동 인식 → 켜기** → ‘나의 가계부’ 허용.
   - 회색으로 막혀 있으면(Android 13 이상): **앱 정보 열기** → 오른쪽 위 **⋮** → **제한된 설정 허용** → 다시 켜기.
3. **자산 → 가족과 같이 쓰기** → 계정 만들기 → 이름(예: 아빠) → **새 가족 가계부 만들기** → 나온 **초대 코드 6자리**를 가족에게 보내기.
4. 업데이트: 같은 주소에서 새 APK 를 받아 덮어 설치하면 기록은 그대로예요.

### 4. iPhone 에 설치 (가족)
1. **Safari** 로 웹앱 주소 열기 (크롬 말고 Safari).
2. 아래 **공유 버튼(□↑) → 홈 화면에 추가**. 이제 홈 화면 아이콘으로 열어요.
3. 아이콘으로 연 앱에서 **자산 → 가족과 같이 쓰기** → 계정 만들기 → 이름(예: 엄마) → **초대 코드로 참여**.
   - 홈 화면 앱과 Safari 는 저장공간이 따로라서, 꼭 **홈 화면 아이콘으로 연 앱에서** 로그인하세요.
4. 결제 문자 기록: 메시지 앱에서 카드 문자를 길게 눌러 **복사** → 가계부 **+ → 결제 문자로 입력 → 복사한 내용 붙여넣기 → 채우기 → 저장**.

---

### 5. 결제 알림 푸시 (선택: 가족 아이폰에 ‘어디서 얼마’)
1. Supabase **SQL Editor** 에서 `supabase/push.sql` 을 실행해요.
2. **Edge Functions → Deploy a new function → Via Editor**, 이름 `notify`, `supabase/functions/notify/index.ts` 내용을 붙여 넣고 Deploy.
3. **Edge Functions → Secrets** 에 `VAPID_PUBLIC_KEY`(앱의 `lib/push/vapid.dart` 값), `VAPID_PRIVATE_KEY`(짝이 되는 비밀 키) 를 넣어요.
4. 아이폰 홈 화면 앱 → 자산 → 가족 가계부 → **결제 알림 받기 → 켜기**.

## 알아 둘 점
- 앱이 꺼져 있을 때 온 결제 알림은 Android 폰에 쌓였다가, **앱을 열면** 기록되고 가족에게 올라가요.
- iPhone 은 iOS 정책상 어떤 앱도 문자를 자동으로 읽을 수 없어요. 그래서 붙여넣기로 대신해요.
- 카드사 문자 형식은 흔히 오는 형식을 기준으로 맞췄어요. 인식이 안 되는 문자가 있으면 그 문자(이름·카드번호는 가려서)를 알려 주세요. `lib/capture/parser.dart` 와 `test/parser_test.dart` 에 추가하면 돼요.
- 아이폰 알림(예산 초과, 반복 거래 날)은 아직 없어요. 다음 단계로 추가할 수 있어요.

## 개발자용

```bash
flutter pub get
flutter test                       # 테스트 (계산·동기화·문자 인식·화면)
flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
flutter build web --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
```

Flutter 3.50 이상. 서버 정보 없이 빌드하면 혼자 쓰는 가계부로 동작해요.

### 구조
```
lib/
  main.dart                    시작 순서: 기록 읽기 → 가족 연결 → 반복 거래 → 결제 알림 처리
  models/models.dart           거래·계좌·반복 거래·분류
  data/sqlite_store.dart       Android 저장소 (SQLite)
  data/prefs_store.dart        웹앱 저장소 (브라우저)
  state/ledger.dart            합계·잔액·통계·반복 거래, 서버 기록 반영
  sync/sync_service.dart       오프라인 대기열, 보내기·받기, 늦게 바꾼 쪽 우선
  sync/supabase_remote.dart    Supabase 연결 (로그인, 가족, 실시간)
  capture/parser.dart          카드·은행 알림 문구 읽기, 분류 짐작
  capture/capture.dart         중복 방지, 승인취소 처리, 계좌 자동 생성
  capture/android_capture.dart Android 알림 대기열 ↔ 앱
  ui/…                         화면 (일일·달력·통계·자산·입력·가족)
android/app/src/main/kotlin/…/PaymentListener.kt   알림 접근 서비스
supabase/schema.sql            서버 테이블·접근 규칙·초대 코드 함수
```
