import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_info.dart';
import '../theme/hexel_theme.dart';

/// About dialog displaying app version, Donate/Support link, GitHub link,
/// and Flutter's auto-generated OSS license viewer.
class HexelAboutDialog extends StatelessWidget {
  const HexelAboutDialog({super.key});

  Future<void> _launchExternal(BuildContext context, String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('リンクを開けませんでした: $url')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;

    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/icon.png',
              width: 76,
              height: 76,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(height: 12),
            const Text(
              HexelAppInfo.appName,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, letterSpacing: 0.6),
            ),
            const SizedBox(height: 2),
            Text(
              'Version ${HexelAppInfo.version}',
              style: TextStyle(color: colors.offsetText, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            Text(
              HexelAppInfo.tagline,
              style: const TextStyle(fontSize: 13.5),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              '巨大ファイル対応・日本語IME直接入力・ワイルドカード検索・\n'
              '10進アドレス＆可変列幅・並列バイナリ比較(Diff)を搭載。',
              style: TextStyle(color: colors.offsetText, fontSize: 12, height: 1.5),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _launchExternal(context, HexelAppInfo.donateUrl),
                icon: const Icon(Icons.favorite_outline, size: 18),
                label: const Text('開発を応援する (Donate)'),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _launchExternal(context, HexelAppInfo.repositoryUrl),
                    icon: const Icon(Icons.code, size: 16),
                    label: const Text('GitHub'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      showLicensePage(
                        context: context,
                        applicationName: HexelAppInfo.appName,
                        applicationVersion: HexelAppInfo.version,
                        applicationLegalese: 'MIT License',
                      );
                    },
                    icon: const Icon(Icons.article_outlined, size: 16),
                    label: const Text('OSSライセンス'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
