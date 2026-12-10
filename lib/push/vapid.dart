/// 결제 알림 푸시 서명 키의 **공개** 부분 (앱에 들어가도 괜찮아요).
/// 짝이 되는 비밀 키는 Supabase → Edge Functions → Secrets 의 VAPID_PRIVATE_KEY 에만 있어요.
const vapidPublicKey = 'BGmG8T90h2hh4Hjuywhqw1pvgUFFGRxQuqeOugVw7SQQE_-GcZymzaIG0h2PMqsxAlXNoP6hYYNEELm1hjUj0w4';
