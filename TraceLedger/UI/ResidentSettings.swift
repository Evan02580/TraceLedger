import SwiftUI

struct ResidentSettings: View {
    @Environment(AppState.self) private var state
    @Environment(Locations.self) private var locations
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: EditMode = .inactive
    @State private var deletion: Deletion?

    private struct Deletion: Identifiable {
        let id: UUID?
        let name: String
    }

    var body: some View {
        Group {
            if locations.residentPlaces.isEmpty && locations.pendingNames.isEmpty {
                introduction
            } else {
                list
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .alert(item: $deletion) { target in
            Alert(
                title: Text("删除「" + target.name + "」？"),
                message: Text("已有足迹会保留。"),
                primaryButton: .destructive(Text(target.id == nil ? "删除名称" : "删除常驻点")) {
                    if let id = target.id {
                        locations.removeResident(id: id)
                        if locations.residentPlaces.count < 2 { mode = .inactive }
                    } else {
                        locations.removePending(target.name)
                    }
                },
                secondaryButton: .cancel(Text("取消")))
        }
    }

    private var introduction: some View {
        ScrollView {
            VStack(spacing: 12) {
                ZStack {
                    Circle().fill(palette.chip)
                    Circle().stroke(palette.accent.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 36, weight: .medium))
                        .foregroundStyle(palette.accent)
                }.frame(width: 84, height: 84).padding(.bottom, 8).accessibilityHidden(true)
                Text("标记常去的地方").font(.title3.bold())
                Text("在地图上为家、公司等地点划定范围。\n记录足迹时，进入范围就会自动填入地名。")
                    .font(.subheadline).foregroundStyle(Ink.sub)
                    .multilineTextAlignment(.center).lineSpacing(4)
                Button {
                    state.open(.resident(nil))
                } label: {
                    ActionLabel(text: "添加常驻点", symbol: "plus")
                }.buttonStyle(Press()).padding(.top, 14).frame(maxWidth: 320)
            }.frame(maxWidth: .infinity).screenMargins(top: 24)
        }.defaultScrollAnchor(.center, for: .alignment)
    }

    private var list: some View {
        List {
            Section {
                ForEach(locations.residentPlaces) { place in
                    row(place)
                        .moveDisabled(locations.residentPlaces.count < 2)
                        .swipeActions(allowsFullSwipe: false) {
                            deleteButton(Deletion(id: place.id, name: place.name))
                        }
                }
                .onMove(perform: locations.moveResidents)
                .listRowBackground(palette.panel)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 14))
            } header: {
                HStack {
                    Button {
                        state.open(.resident(nil))
                    } label: {
                        Label("添加常驻点", systemImage: "plus.circle.fill")
                            .frame(minHeight: 44)
                    }.disabled(mode.isEditing)
                    Spacer(minLength: 8)
                    if locations.residentPlaces.count > 1 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                mode = mode.isEditing ? .inactive : .active
                            }
                        } label: {
                            Text(mode.isEditing ? "完成" : "排序").frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }.font(.body.weight(.medium)).foregroundStyle(palette.accent)
                    .buttonStyle(.borderless).textCase(nil)
            } footer: {
                if !locations.residentPlaces.isEmpty {
                    Text("范围重叠时选最近的中心，距离相同则按列表顺序匹配。")
                        .foregroundStyle(Ink.sub)
                }
            }

            if !locations.pendingNames.isEmpty {
                Section {
                    ForEach(locations.pendingNames, id: \.self) { name in
                        Button {
                            state.open(.resident(nil, pending: name))
                        } label: {
                            HStack {
                                Text(name).foregroundStyle(Ink.main)
                                Spacer()
                                Text("选点").font(.subheadline).foregroundStyle(palette.accent)
                                chevron
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(Press()).disabled(mode.isEditing)
                        .swipeActions(allowsFullSwipe: false) { deleteButton(Deletion(id: nil, name: name)) }
                    }.listRowBackground(palette.panel)
                } header: {
                    Text("待选点").foregroundStyle(Ink.sub)
                } footer: {
                    Text("这些名称来自原来的优先地点。选好位置和半径后才会参与匹配。")
                        .foregroundStyle(Ink.sub)
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.editMode, $mode)
    }

    private func row(_ place: ResidentPlace) -> some View {
        let radius = "半径 \(Int(place.radius)) 米"
        return RecordMenuButton(
            showsEdit: true, open: { state.open(.resident(place)) },
            remove: {
                deletion = Deletion(id: place.id, name: place.name)
            }
        ) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(place.name).font(.body.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(radius).font(.subheadline).foregroundStyle(palette.accent)
                            .monospacedDigit().layoutPriority(1)
                    }
                    Text(place.center.pair).font(.caption).foregroundStyle(Ink.sub)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
                if !mode.isEditing { chevron }
            }.frame(minHeight: 46).contentShape(Rectangle())
        }
        .accessibilityLabel(place.name + "，" + radius + "，" + place.center.pair)
        .accessibilityHint("轻点编辑，长按可编辑或删除，按住拖动可排序")
        .disabled(mode.isEditing)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(Ink.sub).accessibilityHidden(true)
    }

    private func deleteButton(_ target: Deletion) -> some View {
        Button("删除", systemImage: "trash", role: .destructive) { deletion = target }
    }
}
