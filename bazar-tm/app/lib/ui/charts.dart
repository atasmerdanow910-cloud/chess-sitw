import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../core/format/money.dart';
import '../core/theme/tokens.dart';
import '../data/figures.dart';

const _monthsRu = ['январь', 'февраль', 'март', 'апрель', 'май', 'июнь', 'июль', 'август', 'сентябрь', 'октябрь', 'ноябрь', 'декабрь'];
const _monthsTk = ['ýanwar', 'fewral', 'mart', 'aprel', 'maý', 'iýun', 'iýul', 'awgust', 'sentýabr', 'oktýabr', 'noýabr', 'dekabr'];

/// "Ноябрь 2026" / "Noýabr 2026".
String monthTitle(Locale locale, DateTime month) {
  final name = (locale.languageCode == 'tk' ? _monthsTk : _monthsRu)[month.month - 1];
  return '${name[0].toUpperCase()}${name.substring(1)} ${month.year}';
}

/// Orders per day, one column each, oldest on the left. One series: the title names it, no
/// legend. The busiest day carries its figure on the cap; tapping a column shows its day,
/// orders and amount above the chart; "as a list" gives every value without tapping.
class DailyColumns extends StatefulWidget {
  const DailyColumns({super.key, required this.days});

  final List<DayFigure> days;

  @override
  State<DailyColumns> createState() => _DailyColumnsState();
}

class _DailyColumnsState extends State<DailyColumns> {
  int? _picked;
  bool _asList = false;

  String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final days = widget.days;
    if (days.isEmpty) return const SizedBox.shrink();
    final max = days.fold(0, (m, d) => d.orders > m ? d.orders : m);
    final peak = days.lastIndexWhere((d) => d.orders == max);
    final picked = _picked == null ? null : days[_picked!];
    final figures = context.text.labelSmall?.copyWith(color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]);
    const plotHeight = 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The readout: the tapped day, or the whole period.
        SizedBox(
          height: 22,
          child: Text(
            picked == null
                ? '${l.ordersTotal(days.fold(0, (s, d) => s + d.orders))} · ${formatTmt(days.fold(0.0, (s, d) => s + d.amount))}'
                : '${_day(picked.day)} · ${l.ordersTotal(picked.orders)} · ${formatTmt(picked.amount)}',
            style: context.text.titleSmall,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          height: plotHeight + 18,
          child: LayoutBuilder(
            builder: (context, c) {
              final slot = c.maxWidth / days.length;
              final barWidth = (slot - 2).clamp(4.0, 24.0);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < days.length; i++)
                    Semantics(
                      label: '${_day(days[i].day)}: ${formatNumber(days[i].orders)}, ${formatTmt(days[i].amount)}',
                      button: true,
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _picked = _picked == i ? null : i),
                        // The whole slot is the target, not just the painted column.
                        child: SizedBox(
                          width: slot,
                          height: plotHeight + 18,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (i == peak && max > 0) Text(formatNumber(max), style: figures),
                              const SizedBox(height: 2),
                              AnimatedContainer(
                                duration: AppMotion.of(context, AppMotion.normal),
                                curve: AppMotion.easeOut,
                                width: barWidth,
                                height: max == 0 ? 0 : (days[i].orders / max) * (plotHeight - 20),
                                decoration: BoxDecoration(
                                  color: _picked == null || _picked == i ? p.chart1 : p.chart1.withValues(alpha: 0.45),
                                  // 4 px rounded data end, square at the baseline.
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        // Baseline hairline, then the first, middle and last day under it.
        Container(height: 1, color: p.line),
        const SizedBox(height: 4),
        Row(
          children: [
            Text(_day(days.first.day), style: figures),
            const Spacer(),
            Text(_day(days[days.length ~/ 2].day), style: figures),
            const Spacer(),
            Text(_day(days.last.day), style: figures),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: () => setState(() => _asList = !_asList), child: Text(_asList ? l.hide : l.showAsList)),
        ),
        if (_asList)
          for (final d in days.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(width: 56, child: Text(_day(d.day), style: figures)),
                  Expanded(child: Text(formatNumber(d.orders), style: context.text.bodyMedium)),
                  Text(formatTmt(d.amount), style: context.text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                ],
              ),
            ),
      ],
    );
  }
}

/// Subscription income per month, newest first: month · bar · amount on every row, so the
/// list is its own table. One hue; bars grow from one baseline.
class MonthBars extends StatelessWidget {
  const MonthBars({super.key, required this.months});

  final List<MonthFigure> months;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final max = months.fold(0.0, (m, e) => e.amount > m ? e.amount : m);
    return Column(
      children: [
        for (final m in months.reversed)
          Semantics(
            label: '${monthTitle(context.locale, m.month)}: ${formatTmt(m.amount)}',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(monthTitle(context.locale, m.month), style: context.text.bodyMedium)),
                      Text(
                        formatTmt(m.amount),
                        style: context.text.labelMedium?.copyWith(
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (m.amount > 0)
                    FractionallySizedBox(
                      widthFactor: (m.amount / max).clamp(0.02, 1.0),
                      child: Container(
                        height: 10,
                        decoration: BoxDecoration(
                          color: p.chart1,
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                        ),
                      ),
                    )
                  else
                    Container(height: 1, color: p.line),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
