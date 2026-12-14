import SwiftUI

struct DiscussionView: View {
    @State private var category = "全部"
    @State private var showComingSoon = false

    private let categories = ["全部", "📢 公告", "❓ 問題回報", "🗺 路線分享", "💬 閒聊"]

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 12) {
                HStack {
                    Text("💬 討論區")
                        .font(.title2.bold())
                        .foregroundStyle(ShibaTheme.navy)
                    Spacer()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { item in
                            ShibaChip(title: item, selected: category == item) {
                                category = item
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // 置頂公告（唯一一則，其餘文章待雲端接通）
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(ShibaTheme.orange)
                        Text("置頂公告").font(.caption.weight(.bold)).foregroundStyle(ShibaTheme.orange)
                        Spacer()
                        Text("📢 公告").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("討論區即將開放")
                        .font(.headline).foregroundStyle(ShibaTheme.navy)
                    Text("雲端討論區正在準備中，開放後可以在這裡看公告、回報問題、分享路線與閒聊。敬請期待！")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .lineSpacing(3)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shibaCard()

                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 40))
                        .foregroundStyle(ShibaTheme.blue.opacity(0.6))
                    Text("討論區即將開放")
                        .font(.headline).foregroundStyle(ShibaTheme.navy)
                    Text("目前還沒有文章。雲端接通後，這裡會顯示大家的發文。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            Button {
                showComingSoon = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.pencil")
                    Text("發文").font(.headline)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(Capsule().fill(ShibaTheme.blue))
                .shadow(color: ShibaTheme.navy.opacity(0.25), radius: 6, y: 3)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 18)
            .padding(.bottom, 18)
        }
        .background(ShibaTheme.background.ignoresSafeArea())
        .alert("討論區即將開放", isPresented: $showComingSoon) {
            Button("好", role: .cancel) {}
        } message: {
            Text("雲端討論區接通後即可發文，敬請期待。")
        }
    }
}
