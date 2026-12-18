import AppKit
import SwiftUI

struct SigningStatusView: View {
    let diagnostics: SigningDiagnostics
    let application: URL
    let restart: (() -> Void)?

    private var caution: String? {
        if diagnostics.comparison == .changed {
            return "这份 iTools 的签名与上次不同。若授权失效，请在系统设置中仅为受影响的功能重新授权。"
        }
        switch diagnostics.identity.kind {
        case .adHoc: return "临时签名随构建变化。更新后若授权失效，请为当前应用重新授权。"
        case .unsigned, .unknown: return "无法确认签名身份，请先核对应用来源和路径，再决定是否授权。"
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield").foregroundColor(accent)
                Text("当前应用").fontWeight(.semibold)
                Text(diagnostics.identity.kind.rawValue).foregroundColor(InterfaceStyle.secondary)
                Spacer(minLength: 4)
                Text(diagnostics.comparison.rawValue).font(.system(size: 11, weight: .medium))
                    .foregroundColor(diagnostics.comparison == .changed ? .orange : accent)
            }
            Text(verbatim: application.path).font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let caution {
                Label(caution, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let fingerprint = diagnostics.identity.fingerprint {
                    Text("身份指纹 " + fingerprint.prefix(12))
                        .font(.system(size: 11, design: .monospaced)).foregroundColor(InterfaceStyle.secondary)
                        .help(fingerprint)
                }
                Spacer(minLength: 0)
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([application]) }
                if let restart { Button("重新打开 iTools", action: restart) }
            }.controlSize(.small)
        }
        .font(.system(size: 12)).padding(12)
        .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
    }
}
