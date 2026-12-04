import SwiftUI

extension Notification.Name {
    static let macPortalProjectEntry = Notification.Name("nfPortalMacProjectEntry")
}

struct MacProjectEntryChallenge: Equatable, Identifiable {
    let id: String
    let title: String
    let canRecover: Bool
}

struct MacProjectEntryPrompt: View {
    let challenge: MacProjectEntryChallenge
    let submit: (String) async throws -> String?
    let showRecovery: () -> Void
    @State private var credential = ""
    @State private var visible = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "lock").font(.title2)
            Text("잠긴 프로젝트").font(.title2.weight(.semibold))
            Text("\(challenge.title) · 잠금 번호를 입력해야 사용할 수 있습니다.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("잠금 번호 또는 임시 번호")
                HStack {
                    Group {
                        if visible { TextField("잠금 번호 또는 임시 번호", text: $credential) }
                        else { SecureField("잠금 번호 또는 임시 번호", text: $credential) }
                    }
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(unlock)
                    .onChange(of: credential) { _, value in
                        credential = String(value.filter { $0.isASCII && $0.isNumber }.prefix(12))
                    }
                    Button {
                        visible.toggle()
                        focused = true
                    } label: {
                        Image(systemName: visible ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(visible ? "잠금 번호 숨기기" : "잠금 번호 보기")
                }
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.45)))
            }
            if challenge.canRecover {
                Button("잠금 번호 복구 옵션", action: showRecovery).buttonStyle(.link).disabled(busy)
            } else {
                Text("번호를 모르면 프로젝트 소유자에게 문의해 주세요.").foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button(action: unlock) {
                Text(busy ? "확인 중…" : "프로젝트 열기").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(busy || credential.count < 4)
        }
        .padding(24)
        .frame(width: 400)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.3)))
        .onAppear { focused = true }
    }

    private func unlock() {
        guard !busy, credential.count >= 4 else { return }
        let value = credential
        credential = ""
        error = nil
        busy = true
        Task { @MainActor in
            defer { busy = false; focused = true }
            do { error = try await submit(value) }
            catch { self.error = "잠금 상태를 확인한 뒤 다시 시도해 주세요." }
        }
    }
}
