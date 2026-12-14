import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ShiBaWidgetBundle: WidgetBundle {
    var body: some Widget {
        RouteLiveActivityWidget()
    }
}

private let shibaBlue = Color(red: 0x2B / 255, green: 0x7F / 255, blue: 0xFF / 255)
private let shibaNavy = Color(red: 0x16 / 255, green: 0x32 / 255, blue: 0x4F / 255)

struct RouteLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteActivityAttributes.self) { context in
            // 鎖屏／通知中心
            HStack(spacing: 12) {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "location.circle.fill")
                    .font(.title)
                    .foregroundStyle(shibaBlue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.routeName)
                        .font(.headline)
                        .foregroundStyle(shibaNavy)
                        .lineLimit(1)
                    Text("\(context.state.modeTitle)・\(context.state.currentPoint)/\(context.state.totalPoints)・\(context.state.lapText)\(context.state.isPaused ? "・已暫停" : "")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let finish = context.state.estimatedFinish, !context.state.isPaused {
                        Text("預計完成 \(finish, style: .time)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(context.state.currentPoint)/\(context.state.totalPoints)")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(shibaBlue)
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0xE8 / 255, green: 0xF1 / 255, blue: 0xFC / 255))
            .activitySystemActionForegroundColor(shibaNavy)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.modeTitle, systemImage: "location.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(shibaBlue)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.currentPoint)/\(context.state.totalPoints)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(shibaBlue)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.routeName)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        ProgressView(value: context.state.progressFraction)
                            .tint(shibaBlue)
                        HStack {
                            Text(context.state.isPaused ? "已暫停" : context.state.statusText)
                            Spacer()
                            Text(context.state.lapText)
                            if let finish = context.state.estimatedFinish, !context.state.isPaused {
                                Text("・預計 \(finish, style: .time) 完成")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "location.fill")
                    .foregroundStyle(shibaBlue)
            } compactTrailing: {
                Text("\(context.state.currentPoint)/\(context.state.totalPoints)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(shibaBlue)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "location.fill")
                    .foregroundStyle(shibaBlue)
            }
        }
    }
}
