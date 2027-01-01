import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../models/download_task.dart';
import '../services/download_paths.dart';
import '../services/facebook_reels.dart';
import '../services/queue_controller.dart';
import '../services/python_service.dart';
import '../services/runtime_platform.dart';
import '../theme/colors.dart';
import '../widgets/download_task_card.dart';
import '../widgets/app_settings_actions.dart';

/// Nazzelha — build and run a sequential multi-link download queue.
class NazzelhaScreen extends StatefulWidget {
  final ValueChanged<String>? onReview;
  const NazzelhaScreen({super.key, this.onReview});

  @override
  State<NazzelhaScreen> createState() => _NazzelhaScreenState();
}

class _NazzelhaScreenState extends State<NazzelhaScreen> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final controller = context.read<NazzelhaQueueController>();
    await controller.load();
    if (mounted) setState(() => _loaded = true);
  }

  void _showValidationError(String code, String? id) {
    if (!mounted) return;
    final controller = context.read<NazzelhaQueueController>();
    final task = id == null ? null : controller.taskById(id);
    final strings = AppStrings.of(context);
    final message = strings.validationMessage(
      code,
      detected: task?.errorDetail,
      selected: task?.platform,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.errorLight),
    );
  }

  Future<void> _handleStart(String id) async {
    final controller = context.read<NazzelhaQueueController>();
    final error = await controller.start(id);
    if (error != null) _showValidationError(error, id);
  }

  Future<void> _handleResume(String id) async {
    final controller = context.read<NazzelhaQueueController>();
    final error = await controller.resume(id);
    if (error != null) _showValidationError(error, id);
  }

  Future<void> _handleRemove(DownloadTask task) async {
    final controller = context.read<NazzelhaQueueController>();
    final strings = AppStrings.of(context);
    if (task.status.isActive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(strings.cancelDialogTitle),
          content: Text(strings.cancelDialogBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.keep),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(strings.removeAndCancel),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await controller.remove(task.id);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final controller = context.watch<NazzelhaQueueController>();

    final tasks = [controller.draft, ...controller.tasks];
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.appTitle),
        actions: const [AppSettingsActions(), SizedBox(width: 8)],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (context.read<PythonService>().browserTransfers)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(
                          RuntimePlatform.isIOS
                              ? (strings.isAr
                                  ? 'نسخة iOS تجريبية: تستخدم خدمة الويب بحد 96 ميجابايت للملف. أبقِ التطبيق مفتوحًا أثناء التجهيز؛ قد يرفض YouTube طلبات الخدمة.'
                                  : 'iOS preview: uses the hosted service with a 96 MB file limit. Keep the app open while preparing files; YouTube may reject the service.')
                              : strings.isAr
                                  ? 'الويب المجاني: حتى ٩٦ ميجابايت للفيديو وحوالي ٤ دقائق لتجهيزه. احفظ الملفات قبل تحديث الصفحة أو إغلاقها.'
                                  : 'Free web: up to 96 MB per video and about 4 minutes to prepare it. Save files before reloading or closing this tab.',
                          style: Theme.of(context).textTheme.bodySmall)),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: tasks.length,
                    itemBuilder: (context, index) {
                      final task = tasks[index];
                      final url = task.url.trim();
                      final collection = index == 0 &&
                          (FacebookReels.pageUrl(url) != null ||
                              (DownloadPaths.isYoutubePlaylist(url) &&
                                  Uri.parse(url).path == '/playlist'));
                      return DownloadTaskCard(
                        key: ValueKey(task.id),
                        task: task,
                        editable: controller.canEdit(task),
                        isDraft: index == 0,
                        onReview: collection && widget.onReview != null
                            ? () => widget.onReview!(url)
                            : null,
                        onUrlChanged: (u) => controller.updateUrl(task.id, u),
                        onFilenameChanged: (f) =>
                            controller.updateFilename(task.id, f),
                        onModeChanged: (m) => controller.updateMode(task.id, m),
                        onQualityChanged: (q) =>
                            controller.updateQuality(task.id, q),
                        onFetchQualities: () =>
                            controller.fetchQualities(task.id),
                        onStart: () {
                          FocusScope.of(context).unfocus();
                          return _handleStart(task.id);
                        },
                        onResume: () => _handleResume(task.id),
                        onRemove: () => _handleRemove(task),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
