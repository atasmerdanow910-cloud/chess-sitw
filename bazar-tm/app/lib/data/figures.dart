import 'package:material_ui/material_ui.dart';

/// One day of a "per day" chart: orders made that day and their sum in manat.
@immutable
class DayFigure {
  const DayFigure(this.day, this.orders, this.amount);

  final DateTime day;
  final int orders;
  final double amount;
}

@immutable
class MonthFigure {
  const MonthFigure(this.month, this.amount, this.payments);

  final DateTime month;
  final double amount;
  final int payments;
}
