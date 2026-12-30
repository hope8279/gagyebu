import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../state/ledger.dart';
import 'assets_view.dart' show AutoCaptureCard, SectionBox, VersionLabel, confirmDialog, pageBackground;
import 'family_screen.dart' show FamilyCard;
import 'format.dart';

/// 설정 화면을 열어요 (자산 탭 오른쪽 위 ⚙).
Future<void> openSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

/// 가족 가계부, 결제 알림 자동 인식, 데이터, 버전.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      backgroundColor: pageBackground(context),
      appBar: AppBar(title: const Text('설정'), backgroundColor: pageBackground(context)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SectionBox(
            title: '가족 가계부',
            children: [
              const FamilyCard(inBox: true),
              if (l.shared && Ledger.canHide)
                SwitchListTile(
                  key: const Key('quiet'),
                  secondary: const Icon(Icons.lock_outline),
                  title: const Text('조용히 기록하기'),
                  subtitle: const Text('켜 둔 동안 이 기기가 기록하는 내역은 모두 ‘나만 보기’가 돼요. 가족에게 올라가지도, 알림이 가지도 않아요.'),
                  value: l.quiet,
                  onChanged: l.setQuiet,
                ),
            ],
          ),
          const AutoCaptureCard(),
          SectionBox(
            title: '데이터',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  l.shared ? '가족 가계부와 맞춰져요. 전체 ${l.txns.length}건.' : '모든 기록은 이 휴대폰 안에만 저장돼요. 전체 ${l.txns.length}건.',
                  style: TextStyle(color: muted, fontSize: 14),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          SharePlus.instance.share(ShareParams(text: l.exportCsv(), subject: '가계부 내보내기.csv')),
                      icon: const Icon(Icons.ios_share),
                      label: const Text('CSV로 내보내기'),
                    ),
                    if (l.shared)
                      const SizedBox.shrink()
                    else if (l.hasSample)
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: AppColors.expense(context)),
                        onPressed: () async {
                          if (await confirmDialog(context, '예시 데이터를 지울까요?', '모든 예시 내역과 반복 거래가 지워지고, 계좌 잔액은 0원이 돼요.')) {
                            await l.clearAll();
                          }
                        },
                        child: const Text('예시 지우고 새로 시작'),
                      )
                    else
                      TextButton(
                        onPressed: () async {
                          if (await confirmDialog(context, '예시 데이터로 바꿀까요?', '지금까지의 기록이 모두 지워지고 예시 데이터로 바뀌어요.')) {
                            await l.loadSample();
                          }
                        },
                        child: const Text('예시 데이터 채우기'),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SectionBox(title: '앱 정보', children: [VersionLabel()]),
        ],
      ),
    );
  }
}
