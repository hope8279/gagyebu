/// 앱을 만들 때 flutter 가 넣어 주는 버전 (pubspec 의 version, --build-number).
const appVersion = String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: '개발');
const appBuild = String.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: '0');
const appVersionText = '$appVersion ($appBuild)';
