import SwiftUI

/// What has happened on a goal, the even pace beside it, and where it is heading.
struct GoalChartView: View {
  let chart: GoalChart
  /// "40 km", at the end of the target's line.
  let target: String
  let ink: Color
  let dim: Color
  let hairline: Color
  let accent: Color
  var label = SerenityLook.TextStyle(size: 13, scalesWith: .footnote, growth: 1.3)

  /// Room at the right for the target.
  private static let side: CGFloat = 74

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      GeometryReader { box in
        let size = CGSize(width: box.size.width - Self.side, height: box.size.height)
        ZStack(alignment: .topLeading) {
          drawing(size)
          Text(target).look(label).foregroundStyle(dim).lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: Self.side - 8, height: 18, alignment: .leading)
            .offset(x: size.width + 8, y: at(CGPoint(x: 1, y: chart.target), size).y - 9)
        }
      }
      HStack {
        Text(chart.start.formatted(.dateTime.day().month(.wide)))
        Spacer(minLength: 8)
        Text(chart.end.formatted(.dateTime.day().month(.wide)))
      }
      .look(label)
      .foregroundStyle(dim)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .padding(.trailing, Self.side)
    }
    .accessibilityHidden(true)
  }

  private func drawing(_ size: CGSize) -> some View {
    ZStack(alignment: .topLeading) {
      line([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], size).stroke(hairline, lineWidth: 1)
      line([CGPoint(x: 0, y: chart.target), CGPoint(x: 1, y: chart.target)], size).stroke(hairline, lineWidth: 1)
      line([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: chart.target)], size)
        .stroke(ink.opacity(0.26), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 5]))
      if let landing = chart.landing {
        line([chart.now, landing], size).stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
      }
      line(chart.steps, size).stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      Circle().fill(accent).frame(width: 9, height: 9).position(at(chart.now, size))
    }
  }

  private func at(_ point: CGPoint, _ size: CGSize) -> CGPoint {
    CGPoint(x: 4 + point.x * (size.width - 8), y: size.height - 4 - point.y * (size.height - 14))
  }

  private func line(_ points: [CGPoint], _ size: CGSize) -> Path {
    Path { $0.addLines(points.map { at($0, size) }) }
  }
}
