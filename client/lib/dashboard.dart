import 'package:flutter/material.dart';

import 'ledger.dart';

enum ClaimView { all, decision, unpaid, paid, payment }

bool claimIsOpen(Json claim) =>
    ['Submitted', 'Returned', 'Approved', 'Payable'].contains(claim['status']);

bool claimNeedsDecision(Json claim, String role) {
  if (claim['reviewer'] != role) return false;
  if (role == 'headoffice') {
    return ['Approved', 'Payable'].contains(claim['status']);
  }
  return ['supervisor', 'siteengineer', 'pm'].contains(role) &&
      claim['status'] == 'Submitted';
}

List<Json> filterDashboardClaims(
  Iterable<Json> claims,
  String role,
  ClaimView view,
) => claims
    .where(
      (claim) => switch (view) {
        ClaimView.all => true,
        ClaimView.decision => claimNeedsDecision(claim, role),
        ClaimView.unpaid => claimIsOpen(claim),
        ClaimView.paid => claim['status'] == 'Paid',
        ClaimView.payment =>
          role == 'headoffice' &&
              claim['status'] == 'Payable' &&
              claim['reviewer'] == role,
      },
    )
    .toList();

String dashboardMoney(BigInt value) {
  final magnitude = value.abs();
  return '${value.isNegative ? '-' : ''}₹${magnitude ~/ BigInt.from(100)}.${(magnitude % BigInt.from(100)).toString().padLeft(2, '0')}';
}

class ClaimMetric {
  ClaimMetric(this.label, Iterable<Json> claims)
    : count = claims.length,
      amount = claims.fold<BigInt>(
        BigInt.zero,
        (sum, claim) => sum + BigInt.from(claim['amount'] as int),
      );
  final String label;
  final int count;
  final BigInt amount;
  String get text => '$label: $count · ${dashboardMoney(amount)}';
}

class ClaimDashboardSummary {
  ClaimDashboardSummary({
    required String role,
    required String account,
    required Iterable<Json> claims,
    required Iterable<Json> pending,
    required String project,
    required String building,
  }) {
    final scoped = claims
        .where(
          (c) =>
              c['project'] == project &&
              c['building'] == building &&
              (role != 'technician' || c['claimant'] == account),
        )
        .toList();
    localPending = pending
        .where((c) => c['project'] == project && c['building'] == building)
        .length;
    title = switch (role) {
      'technician' => 'My expense overview',
      'supervisor' => 'Supervisor review desk',
      'siteengineer' => 'Site Engineer review desk',
      'pm' => 'Project Manager overview',
      'headoffice' => 'Head Office payment desk',
      _ => 'Claims overview',
    };
    if (role == 'technician') {
      metrics = [
        ClaimMetric('Submitted unpaid', scoped.where(claimIsOpen)),
        ClaimMetric('Paid', scoped.where((c) => c['status'] == 'Paid')),
      ];
    } else if (role == 'headoffice') {
      metrics = [
        ClaimMetric(
          'To mark payable',
          scoped.where(
            (c) => c['status'] == 'Approved' && c['reviewer'] == role,
          ),
        ),
        ClaimMetric(
          'Ready for payment',
          scoped.where(
            (c) => c['status'] == 'Payable' && c['reviewer'] == role,
          ),
        ),
        ClaimMetric('Paid claims', scoped.where((c) => c['status'] == 'Paid')),
      ];
    } else {
      metrics = [
        ClaimMetric(
          role == 'pm' ? 'PM decisions' : 'Needs your review',
          scoped.where((c) => claimNeedsDecision(c, role)),
        ),
        ClaimMetric('Unpaid project claims', scoped.where(claimIsOpen)),
        ClaimMetric(
          'Paid project claims',
          scoped.where((c) => c['status'] == 'Paid'),
        ),
      ];
    }
  }
  late final String title;
  late final List<ClaimMetric> metrics;
  late final int localPending;
}

class EmployeeDashboard extends StatelessWidget {
  const EmployeeDashboard({
    super.key,
    required this.role,
    required this.account,
    required this.project,
    required this.building,
    required this.claims,
    required this.pending,
    this.loaded = true,
  });
  final String role, account, project, building;
  final Iterable<Json> claims, pending;
  final bool loaded;
  @override
  Widget build(BuildContext context) {
    final summary = ClaimDashboardSummary(
      role: role,
      account: account,
      project: project,
      building: building,
      claims: claims,
      pending: pending,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(summary.title, style: Theme.of(context).textTheme.titleMedium),
            Text(
              'For $project / $building',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!loaded) const Text('Refresh to load current claim totals'),
            if (loaded)
              for (final metric in summary.metrics) Text(metric.text),
            if (['technician', 'supervisor'].contains(role))
              Text('Waiting to sync: ${summary.localPending} (device only)'),
          ],
        ),
      ),
    );
  }
}

class ClaimFilterBar extends StatelessWidget {
  const ClaimFilterBar({
    super.key,
    required this.role,
    required this.selected,
    required this.onChanged,
  });
  final String role;
  final ClaimView selected;
  final ValueChanged<ClaimView>? onChanged;
  @override
  Widget build(BuildContext context) {
    final choices = <ClaimView, String>{
      ClaimView.all: 'All',
      if (role == 'technician') ...{
        ClaimView.unpaid: 'Unpaid',
        ClaimView.paid: 'Paid',
      } else
        ClaimView.decision: 'Needs my decision',
      if (role == 'headoffice') ClaimView.payment: 'Ready for payment',
    };
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final entry in choices.entries)
          ChoiceChip(
            label: Text(entry.value),
            selected: selected == entry.key,
            onSelected: onChanged == null ? null : (_) => onChanged!(entry.key),
          ),
      ],
    );
  }
}
