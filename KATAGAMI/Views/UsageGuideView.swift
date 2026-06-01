import SwiftUI

struct UsageGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GuideSection(
                    symbolName: "camera.viewfinder",
                    title: "撮影",
                    text: "型紙を真上から撮影し、10cm四方の基準マーカーを同じ写真に入れます。影が強い場合は、明るい場所で撮り直すと輪郭を読み取りやすくなります。"
                )

                GuideSection(
                    symbolName: "viewfinder",
                    title: "対象選択",
                    text: "画像を読み込んだら、型紙対象の角マーカーと基準マーカーを確認します。型紙対象は複数選択でき、基準マーカーは1つだけ使います。"
                )

                GuideSection(
                    symbolName: "lasso",
                    title: "型紙編集",
                    text: "型紙モードでは角マーカーを追加・移動できます。基準モードでは緑の四隅を基準マーカーの角に合わせます。"
                )

                GuideSection(
                    symbolName: "magnifyingglass",
                    title: "拡大編集",
                    text: "編集画面ではピンチ操作、またはキャンバス上の拡大縮小ボタンで表示倍率を変えられます。拡大中は余白をドラッグして表示位置を動かせます。"
                )

                GuideSection(
                    symbolName: "tray.and.arrow.down",
                    title: "履歴と出力",
                    text: "取り込んだ型紙は履歴に保存され、開始画面から再開できます。編集後は履歴保存ボタンで上書きし、共有ボタンからPDFを書き出します。"
                )
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("使い方")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GuideSection: View {
    var symbolName: String
    var title: String
    var text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)

                Text(text)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

#Preview {
    NavigationStack {
        UsageGuideView()
    }
}
