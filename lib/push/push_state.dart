enum PushState {
  /// 이 브라우저는 알림을 못 받아요 (안드로이드 앱, 오래된 iOS 등)
  unsupported,

  /// 아이폰: 사파리에서 그냥 열었어요 → 홈 화면에 추가한 앱에서만 돼요
  needsHomeScreen,

  /// 알림을 거부했어요 → 설정에서 다시 허용해야 해요
  denied,
  off,
  on,
}

class PushSub {
  PushSub(this.endpoint, this.p256dh, this.auth);
  final String endpoint;
  final String p256dh;
  final String auth;
}
