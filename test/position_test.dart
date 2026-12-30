import 'package:flutter_test/flutter_test.dart';
import 'package:sz_alarm/ui/draw_tools.dart';

void main() {
  test('a tapped position is 1 to 2, on the right sides', () {
    final long = Shape(ShapeKind.longPosition, const Anchor(0, 100), const Anchor(0, 100))..defaults(60, 5);
    expect([long.stop, long.b.price, long.rewardRisk], [95, 110, 2]);
    final short = Shape(ShapeKind.shortPosition, const Anchor(0, 100), const Anchor(0, 100))..defaults(60, 5);
    expect([short.stop, short.b.price, short.rewardRisk], [105, 90, 2]);
  });

  test('stop and target cannot cross the entry', () {
    final long = Shape(ShapeKind.longPosition, const Anchor(0, 100), const Anchor(0, 100))..defaults(60, 5);
    long.dragPosition(1, const Anchor(0, 90), 60, 1);
    long.dragPosition(2, const Anchor(0, 120), 60, 1);
    expect([long.b.price, long.stop], [101, 99]);
  });

  test('the stop is saved with the drawing, and old drawings still load', () {
    final long = Shape(ShapeKind.longPosition, const Anchor(0, 100), const Anchor(0, 100))..defaults(60, 5);
    expect(Shape.decode(Shape.encode([long])).single.stop, 95);
    expect(Shape.decode('[["trend",0,1,60,2,0]]').single.stop, 0);
  });
}
