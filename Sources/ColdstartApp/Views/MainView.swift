import SwiftUI
import ColdstartCore

struct MainView: View {
    @ObservedObject var vm: LauncherViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Fixed Top Header + Tab Switcher
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 10) {
                    Circle()
                        .fill(vm.isServerRunning ? Color.green : (vm.systemSnapshot.hasFailures ? Color.orange : Color.signalRed))
                        .frame(width: 10, height: 10)
                        .shadow(color: (vm.isServerRunning ? Color.green : Color.signalRed).opacity(0.6), radius: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Coldstart")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.white)
                        Text("\(vm.config.activeModel.displayName) · \(vm.systemSnapshot.hardware.chipName) · \(String(format: "%.0f", vm.systemSnapshot.hardware.totalRAMGiB)) GiB")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()

                    if vm.isServerRunning {
                        Button(action: { vm.stopServer() }) {
                            Label("Stop", systemImage: "stop.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.red.opacity(0.85)))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Picker("", selection: $vm.selectedTab) {
                    ForEach(LauncherViewModel.AppTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 18)
            .padding(.top, 30)
            .padding(.bottom, 10)

            // Scrollable Middle Content (adapts cleanly to 13"/14"/16" screens)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    if vm.selectedTab == .diagnostics {
                        DiagnosticsView(vm: vm)
                    } else {
                        launcherControls
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }

            // Fixed Bottom Footer (RAM Bar + Primary Action Button always visible above Dock)
            if vm.selectedTab == .launcher {
                Divider().opacity(0.18)
                launcherFooter
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
            } else if let note = vm.statusBanner {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            }
        }
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        .background(Color.bgCanvas)
        .preferredColorScheme(.dark)
    }

    private var launcherControls: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Setup banner if model or llama-server is missing
            if vm.systemSnapshot.needsSetup {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("First-time setup needed (\(vm.systemSnapshot.recommendation.tierLabel))")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("Will compile llama.cpp with Metal and download \(vm.systemSnapshot.recommendation.quant.filename).")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    Spacer()
                    Button("Run Setup") { vm.runAutoSetupInTerminal() }
                        .controlSize(.small)
                }
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.16)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.55), lineWidth: 1))
            }

            // Model Picker + Add Any Hugging Face Model
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("MODEL (DEFAULT: MUSE GLIMMER 1.5)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                        .tracking(0.8)
                    Spacer()
                    Button(vm.showingAddModel ? "Close" : "+ Hugging Face…") {
                        vm.showingAddModel.toggle()
                    }
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Picker("", selection: Binding(
                            get: { vm.config.activeModel.id },
                            set: { vm.selectModel(id: $0) }
                        )) {
                            ForEach(vm.config.models) { model in
                                Text(model.displayName).tag(model.id)
                            }
                        }
                        .labelsHidden()

                        Button("Local .gguf…") { vm.chooseLocalGGUF() }
                            .controlSize(.small)
                    }

                    if vm.showingAddModel {
                        Divider().opacity(0.2)
                        HStack(spacing: 8) {
                            TextField("https://huggingface.co/owner/repo or owner/repo:Q4_K_M", text: $vm.huggingFaceInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onSubmit { vm.addModelFromHuggingFace() }
                            Button("Download") { vm.addModelFromHuggingFace() }
                                .controlSize(.small)
                        }
                        Text("Paste any Hugging Face GGUF URL or repo — Coldstart auto-picks the right quant for your Mac's RAM.")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.5))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }

            // Presets
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("PERFORMANCE PRESET")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                        .tracking(0.8)
                    Spacer()
                    if vm.config.matchingPreset == nil {
                        Text("Custom")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Color.signalRed)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Preset.allCases) { preset in
                        PresetCard(
                            preset: preset,
                            isSelected: vm.config.matchingPreset == preset,
                            isHovered: vm.hoveredPreset == preset,
                            onHoverChange: { hovering in
                                vm.hoveredPreset = hovering ? preset : (vm.hoveredPreset == preset ? nil : vm.hoveredPreset)
                            }
                        ) {
                            vm.selectPreset(preset)
                        }
                    }
                }
            }

            // Fine-Tune Switches
            VStack(alignment: .leading, spacing: 8) {
                Text("FINE-TUNE SWITCHES")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .tracking(0.8)

                VStack(spacing: 10) {
                    HStack {
                        Text("Reasoning Effort")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 118, alignment: .leading)
                        Picker("", selection: $vm.config.effort) {
                            ForEach(ReasoningEffort.allCases) { e in
                                Text(e.label).tag(e)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: vm.config.effort) { vm.persistConfig() }
                    }

                    HStack {
                        Text("Context Window")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 118, alignment: .leading)
                        Picker("", selection: $vm.config.contextSize) {
                            ForEach(vm.contextOptions) { c in
                                Text(c.label).tag(c)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: vm.config.contextSize) { vm.persistConfig() }
                    }

                    HStack {
                        Text("KV Cache")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 118, alignment: .leading)
                        Picker("", selection: $vm.config.kvType) {
                            ForEach(KVType.allCases) { k in
                                Text(k.label).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: vm.config.kvType) { vm.persistConfig() }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }

            // Dynamic Workspace & Mode
            VStack(alignment: .leading, spacing: 8) {
                Text("WORKSPACE & INTERFACE")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .tracking(0.8)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(vm.config.pinnedWorkspaces, id: \.self) { folder in
                                    WorkspacePill(
                                        path: folder,
                                        isSelected: vm.config.projectDir == folder,
                                        canRemove: vm.config.pinnedWorkspaces.count > 1,
                                        onSelect: { vm.selectWorkspace(folder) },
                                        onRemove: { vm.unpinWorkspace(folder) }
                                    )
                                }
                            }
                        }
                        Button("+ Pin Folder…") { vm.chooseAndPinFolder() }
                            .controlSize(.small)
                    }

                    Text(vm.config.projectDir)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Divider().opacity(0.2)

                    Picker("", selection: $vm.config.mode) {
                        ForEach(LaunchMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: vm.config.mode) { vm.persistConfig() }

                    Text(vm.config.mode.detail)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }
        }
    }

    private var launcherFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Memory Bar & Metal Boost
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(String(format: "Est. RAM: %.1f / %.0f GiB", vm.memoryEstimate.totalGiB, vm.systemSnapshot.hardware.totalRAMGiB))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                        Spacer()
                        let metalMB = vm.systemSnapshot.hardware.metalWiredLimitMB
                        Text(metalMB > 0 ? "Metal: \(metalMB / 1024) GB Boosted" : "Metal: Default")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(metalMB > 0 ? .green : .white.opacity(0.5))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule()
                                .fill(vm.memoryEstimate.totalGiB > (vm.systemSnapshot.hardware.totalRAMGiB - 4.0) ? Color.orange : Color.signalRed)
                                .frame(width: min(geo.size.width, geo.size.width * CGFloat(vm.memoryEstimate.totalGiB / max(vm.systemSnapshot.hardware.totalRAMGiB, 1.0))))
                        }
                    }
                    .frame(height: 5)
                }

                if let boostMB = vm.systemSnapshot.recommendation.recommendMetalBoostMB,
                   vm.systemSnapshot.hardware.metalWiredLimitMB < boostMB {
                    Button("Boost Metal") { vm.boostMetalLimit() }
                        .controlSize(.small)
                }
            }

            // Primary Launch Button
            Button(action: {
                if vm.systemSnapshot.needsSetup {
                    vm.runAutoSetupInTerminal()
                } else {
                    vm.launchInTerminal()
                }
            }) {
                HStack(spacing: 8) {
                    Image(systemName: vm.systemSnapshot.needsSetup ? "arrow.down.circle.fill" : "terminal.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(vm.systemSnapshot.needsSetup ? "Run Auto-Setup in Terminal" : "Launch \(vm.config.mode.label) in Terminal")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.signalRed)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [])

            if let note = vm.statusBanner {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}
