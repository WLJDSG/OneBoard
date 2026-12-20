import SwiftUI

/// 样板间的远端画面完全由本地形状和虚构文字组成，不读取用户屏幕。
@MainActor
struct RemoteSlide: View {
    let page: Int
    var title: String = ""

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            ZStack(alignment: .leading) {
                RemoteLandscape(variant: page)
                VStack(alignment: .leading, spacing: w * 0.018) {
                    Text("FIELD NOTES    /    0\(page + 1)")
                        .font(.system(size: w * 0.017, weight: .semibold, design: .monospaced))
                        .tracking(w * 0.003)
                    Text(title.isEmpty ? ["山湖之间", "清晨薄雾", "林间漫步", "月下归航"][page] : title)
                        .font(.system(size: w * 0.092, weight: .semibold, design: .serif))
                        .lineLimit(1).minimumScaleFactor(0.35)
                    Rectangle().frame(width: w * 0.082, height: max(1, w * 0.004))
                        .padding(.top, w * 0.008)
                    Text("自然观察计划   ·   影像手记")
                        .font(.system(size: w * 0.022, weight: .medium))
                        .tracking(w * 0.002)
                }
                .foregroundStyle(.white)
                .frame(width: w * 0.53, alignment: .leading)
                .padding(.leading, w * 0.085)
                .offset(y: w * 0.026)
            }
        }.clipped()
    }
}

@MainActor
struct RemoteTrafficLights: View {
    var body: some View {
        HStack(spacing: 7) {
            ForEach([Color.red, .orange, .green], id: \.self) { Circle().fill($0).frame(width: 11, height: 11) }
        }
    }
}

/// 统一在 1120 × 700 的坐标系中排版。缩放只影响本地视口。
@MainActor
private struct RemoteEditor: View {
    @ObservedObject var session: RemoteDemo
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Image(systemName: "apple.logo").font(.system(size: 16))
                Text("Keynote").bold()
                ForEach(["文件", "编辑", "插入", "幻灯片", "格式", "播放", "窗口", "帮助"], id: \.self) { Text($0) }
                Spacer()
                Image(systemName: "wifi")
                Image(systemName: "battery.100")
                Image(systemName: "magnifyingglass")
                Text("周四  9:41")
            }
            .font(.system(size: 13, weight: .medium)).padding(.horizontal, 18)
            .frame(height: 29).foregroundStyle(.white)
            .background(Color(red: 0.14, green: 0.23, blue: 0.36), in: Rectangle())
            HStack(spacing: 18) {
                RemoteTrafficLights()
                Image(systemName: "sidebar.left")
                Label("100%", systemImage: "magnifyingglass")
                Image(systemName: "plus")
                Spacer()
                Image(systemName: "play.fill").foregroundStyle(.blue)
                Text("山湖之间.key").bold()
                Spacer()
                ForEach(["tablecells", "chart.bar", "textformat", "square.on.circle", "photo", "paintbrush"], id: \.self) {
                    Image(systemName: $0)
                }
            }
            .font(.system(size: 15)).padding(.horizontal, 20)
            .frame(height: 52).background(Color(white: 0.98), in: Rectangle())
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { index in
                        HStack(spacing: 9) {
                            Text("\(index + 1)").font(.system(size: 14, weight: .medium))
                                .foregroundStyle(session.page == index ? Color.white : .secondary)
                            RemoteLandscape(variant: index).frame(width: 125, height: 70).clipShape(.rect(cornerRadius: 4))
                        }
                        .frame(width: 168, height: 92)
                        .background(session.page == index ? Color.blue : .clear, in: .rect(cornerRadius: 9))
                    }
                    Spacer()
                }.padding(7).background(Color(white: 0.94), in: Rectangle())
                RemoteSlide(page: session.page, title: session.titles[session.page])
                    .frame(width: 882, height: 496)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.81), in: Rectangle())
            }
            HStack(spacing: 12) {
                Image(systemName: "rectangle.grid.2x2")
                Text("幻灯片 \(session.page + 1) / 4")
                Spacer()
                Image(systemName: "person.2")
                Text("演讲者备注")
                Image(systemName: "sidebar.right")
            }
            .padding(.horizontal, 19).frame(height: 30).background(Color(white: 0.98), in: Rectangle())
        }
        .foregroundStyle(Color(white: 0.18))
        .frame(width: 1120, height: 700)
        .environment(\.colorScheme, .light)
    }
}

@MainActor
struct RemoteCanvasView: View {
    @ObservedObject var session: RemoteDemo
    @State private var pinch: (zoom: CGFloat, pan: CGSize)?
    @State private var contact: Contact?
    var mouse = false

    private struct Contact {
        let start: CGPoint
        let time: Date
        let pan: CGSize
        var panning = false
        var dragging = false
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let zoom = session.zoom
            ZStack {
                Color.black
                ZStack {
                    if session.playing {
                        if !session.blackout {
                            RemoteSlide(page: session.page, title: session.titles[session.page])
                                .aspectRatio(16/9, contentMode: .fit)
                        }
                    } else {
                        RemoteEditor(session: session).scaleEffect(size.width / 1120)
                            .frame(width: size.width, height: size.height)
                    }
                    if !session.playing && !mouse {
                        Image(systemName: "cursorarrow")
                            .font(.system(size: max(14, size.width * 0.028), weight: .heavy))
                            .foregroundStyle(.white)
                            .shadow(color: .black, radius: 1.4)
                            .position(x: session.point.x * size.width, y: session.point.y * size.height)
                    }
                }.scaleEffect(zoom)
                    .offset(x: session.pan.width * size.width, y: session.pan.height * size.height)
            }
            .clipped().contentShape(Rectangle())
            .gesture(touch(in: size), including: mouse ? .none : .all)
            .gesture(magnification, including: mouse ? .none : .all)
            .task(id: contact?.time) {
                guard let press = contact else { return }
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard contact?.time == press.time, contact?.panning == false else { return }
                contact?.dragging = true
                setPointer(press.start, size: size)
                if session.gestures { session.hint("正在拖动") }
            }
            .onChange(of: size) { _, _ in contact = nil; pinch = nil }
            .overlay { if mouse { RemoteMacInput(session: session) } }
        }
        .aspectRatio(1.6, contentMode: .fit)
        .overlay(alignment: .top) {
            if let message = session.message {
                Text(message).font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .foregroundStyle(.white).background(.black.opacity(0.8), in: Capsule())
                    .padding(.top, 10).allowsHitTesting(false)
            }
        }
    }

    private func touch(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinch == nil, size.width > 0, size.height > 0 else { return }
                if contact == nil {
                    contact = Contact(start: value.startLocation, time: value.time, pan: session.pan)
                }
                guard let start = contact else { return }
                if start.dragging {
                    setPointer(value.location, size: size)
                } else if start.panning || hypot(value.translation.width, value.translation.height) > 8 {
                    contact?.panning = true
                    constrainPan(x: start.pan.width + value.translation.width / size.width,
                                 y: start.pan.height + value.translation.height / size.height)
                }
            }
            .onEnded { value in
                defer { contact = nil }
                guard let start = contact, !start.panning, pinch == nil else { return }
                setPointer(value.location, size: size)
                if start.dragging {
                    if session.gestures { session.hint("已松开") }
                } else {
                    session.click()
                }
            }
    }

    private var magnification: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                contact = nil
                if pinch == nil { pinch = (session.zoom, session.pan) }
                guard let pinch else { return }
                session.zoom = min(4, max(1, pinch.zoom * value.magnification))
                let ratio = session.zoom / pinch.zoom
                let anchor = value.startAnchor
                constrainPan(x: pinch.pan.width * ratio + (anchor.x - 0.5) * (1 - ratio),
                             y: pinch.pan.height * ratio + (anchor.y - 0.5) * (1 - ratio))
            }
            .onEnded { _ in pinch = nil }
    }

    private func constrainPan(x: CGFloat, y: CGFloat) {
        let limit = (session.zoom - 1) / 2
        session.pan = CGSize(width: min(limit, max(-limit, x)), height: min(limit, max(-limit, y)))
    }

    private func setPointer(_ location: CGPoint, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let x = (location.x / size.width - 0.5 - session.pan.width) / session.zoom + 0.5
        let y = (location.y / size.height - 0.5 - session.pan.height) / session.zoom + 0.5
        session.move(x: x, y: y)
    }
}
