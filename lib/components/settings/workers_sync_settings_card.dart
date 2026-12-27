import 'package:material_ui/material_ui.dart';
import 'package:saber/data/workers_sync/workers_sync_client.dart';
import 'package:saber/data/workers_sync/workers_sync_service.dart';

/// Compact settings & status card for Workers sync (MVP #16 / #17).
///
/// Kept self-contained so `lib/pages/home/settings.dart` only needs a single
/// line to mount it.
class WorkersSyncSettingsCard extends StatelessWidget {
  const WorkersSyncSettingsCard({super.key});

  String _formatLastSync(int? ms) {
    if (ms == null) return 'Never';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  Future<void> _showConfigureDialog(BuildContext context) async {
    final service = WorkersSyncService.instance;
    final urlController = TextEditingController(text: service.serverUrl ?? '');
    final tokenController = TextEditingController();
    String? errorText;
    var testing = false;

    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setState) {
            Future<void> saveAndVerify() async {
              final rawUrl = urlController.text.trim();
              final rawToken = tokenController.text.trim();
              final uri = Uri.tryParse(rawUrl);
              if (uri == null ||
                  (!uri.isScheme('https') && !uri.isScheme('http')) ||
                  uri.host.isEmpty) {
                setState(() => errorText = 'Enter a valid http(s) server URL.');
                return;
              }
              if (rawToken.isEmpty) {
                setState(() => errorText = 'Enter a device token.');
                return;
              }

              setState(() {
                testing = true;
                errorText = null;
              });

              final testClient = WorkersSyncClient(
                baseUrl: uri,
                deviceToken: rawToken,
              );
              try {
                await testClient.getMe();
                await service.configure(
                  serverUrl: rawUrl,
                  deviceToken: rawToken,
                );
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              } catch (e) {
                if (!context.mounted) return;
                setState(() {
                  testing = false;
                  errorText = 'Verification failed: $e';
                });
              } finally {
                testClient.close();
              }
            }

            return AlertDialog(
              title: const Text('Workers Sync'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: urlController,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Server URL',
                      hintText: 'https://your-worker.workers.dev',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: tokenController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Device Token',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorText!,
                      style: TextStyle(
                        color: ColorScheme.of(context).error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: testing
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: testing ? null : saveAndVerify,
                  child: Text(testing ? 'Verifying...' : 'Verify & Save'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      urlController.dispose();
      tokenController.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = WorkersSyncService.instance;
    final colorScheme = ColorScheme.of(context);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final configured = service.isConfigured;
        final hasError = service.lastError != null;
        final statusColor = !configured
            ? colorScheme.onSurfaceVariant
            : hasError
            ? colorScheme.error
            : colorScheme.primary;

        final statusLabel = !configured
            ? 'Not configured'
            : service.isSyncing
            ? 'Syncing...'
            : hasError
            ? 'Error'
            : 'Ready';

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_sync, color: statusColor),
                    const SizedBox(width: 8),
                    const Text(
                      'Workers Sync',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      statusLabel,
                      style: TextStyle(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (configured) ...[
                  Text('Server: ${service.serverUrl ?? ''}'),
                  Text('Last sync: ${_formatLastSync(service.lastSyncAtMs)}'),
                  Text('Pending changes: ${service.pendingCount}'),
                  if (hasError)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        service.lastError!,
                        style: TextStyle(
                          color: colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ] else
                  const Text(
                    'Connect to a self-hosted Cloudflare Workers sync server.',
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => _showConfigureDialog(context),
                      child: Text(configured ? 'Reconfigure' : 'Configure'),
                    ),
                    if (configured)
                      OutlinedButton(
                        onPressed: service.isSyncing ? null : service.syncNow,
                        child: const Text('Sync now'),
                      ),
                    if (configured)
                      TextButton(
                        onPressed: service.isSyncing
                            ? null
                            : service.clearConfig,
                        child: const Text('Disconnect'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
