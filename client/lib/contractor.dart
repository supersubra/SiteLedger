import 'package:flutter/material.dart';

import 'ledger.dart';
import 'subcontracts.dart';

typedef ContractorRequest = Future<dynamic> Function(String path, [Json? body]);

class ContractorScreen extends StatefulWidget {
  const ContractorScreen({
    super.key,
    required this.account,
    required this.request,
    required this.onSignOut,
  });

  final String account;
  final ContractorRequest request;
  final VoidCallback onSignOut;

  @override
  State<ContractorScreen> createState() => _ContractorScreenState();
}

class _ContractorScreenState extends State<ContractorScreen> {
  List<Json> packages = [];
  String message = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      packages = [];
      message = '';
    });
    try {
      final next = List<Json>.from(await widget.request('contractor/packages'));
      if (mounted) setState(() => packages = next);
    } catch (error) {
      if (mounted) setState(() => message = error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Assigned work packages'),
      actions: [
        IconButton(
          tooltip: 'Refresh packages',
          onPressed: busy ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
        TextButton(onPressed: widget.onSignOut, child: const Text('Sign out')),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('${widget.account} · Contractor'),
            const SizedBox(height: 12),
            const Text(
              'Only work packages explicitly assigned to your account appear here. Contact Head Office for access changes.',
            ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
            if (!busy && packages.isEmpty && message.isEmpty)
              const Text('No assigned work packages.'),
            for (final package in packages)
              ListTile(
                title: Text(package['name']),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy
                    ? null
                    : () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => ContractorSubcontractsScreen(
                              request: widget.request,
                              account: widget.account,
                              packageId: package['id'] as int,
                              packageName: package['name'] as String,
                            ),
                          ),
                        );
                        if (mounted) await refresh();
                      },
                subtitle: Text(
                  '${package['project']} · Level ${package['level']}',
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
