import ActivityKit
import SwiftUI
import WidgetKit

private typealias TimerState = MonteOreAttributes.ContentState

private extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    static let sunshine = Color(rgb: 0xFFDA36)
}

// La scena ricorda l'ora di partenza e non richiede aggiornamenti periodici.
private struct AlpineLight {
    enum Phase {
        case sunrise, day, sunset, night
    }

    let phase: Phase
    let sky, haze, glow, sun, snow, ice, shadow, foreground: Color
    var night: Bool { phase == .night }

    static func at(_ start: Date) -> Self {
        switch Calendar.current.component(.hour, from: start) {
        case 5..<9:
            return Self(phase: .sunrise, sky: 0x3B66AD, haze: 0xFFB387, glow: 0xFFB64A, sun: 0xFFF9E5,
                        snow: 0xFFF1CD, ice: 0xFF9399, shadow: 0x494A99, foreground: 0x121741)
        case 9..<17:
            return Self(phase: .day, sky: 0x0272B9, haze: 0x54CFFF, glow: 0xFFBC67, sun: 0xFFFFB8,
                        snow: 0xF5FCFF, ice: 0x55C6FF, shadow: 0x145593, foreground: 0x011D3C)
        case 17..<21:
            return Self(phase: .sunset, sky: 0x69368A, haze: 0xFA4577, glow: 0xFF7924, sun: 0xFFF593,
                        snow: 0xFFE2A4, ice: 0xFF7178, shadow: 0x653983, foreground: 0x170F38)
        default:
            return Self(phase: .night, sky: 0x191455, haze: 0x417BF1, glow: 0x34F4DD, sun: 0xF4FFFF,
                        snow: 0xBDFFF5, ice: 0x4EAEFF, shadow: 0x222975, foreground: 0x080E31)
        }
    }

    private init(phase: Phase, sky: UInt32, haze: UInt32, glow: UInt32, sun: UInt32,
                 snow: UInt32, ice: UInt32, shadow: UInt32, foreground: UInt32) {
        self.phase = phase
        self.sky = Color(rgb: sky)
        self.haze = Color(rgb: haze)
        self.glow = Color(rgb: glow)
        self.sun = Color(rgb: sun)
        self.snow = Color(rgb: snow)
        self.ice = Color(rgb: ice)
        self.shadow = Color(rgb: shadow)
        self.foreground = Color(rgb: foreground)
    }
}

private func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
    var path = Path()
    path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
    path.closeSubpath()
    return path
}

private struct AlpinePanorama: View {
    let light: AlpineLight
    private let frame = Path(CGRect(x: 0, y: 0, width: 360, height: 106))

    var body: some View {
        Canvas { canvas, size in
            // Tavola 360 x 106. La parte superiore resta scura per il testo dell'isola.
            canvas.scaleBy(x: size.width / 360, y: size.height / 106)
            sky(in: canvas)
            mountains(in: canvas)
            lake(in: canvas)
            canvas.fill(frame, with: .linearGradient(
                Gradient(colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.48)]),
                startPoint: .zero, endPoint: CGPoint(x: 360, y: 0)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func vertical(_ colors: [Color], _ from: CGFloat, _ to: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
    }

    private func sky(in canvas: GraphicsContext) {
        canvas.fill(frame, with: vertical([.black, light.sky.opacity(0.28), light.sky, light.haze], 0, 76))
        let height: CGFloat
        switch light.phase {
        case .sunrise: height = 55
        case .day: height = 49
        case .sunset: height = 59
        case .night: height = 46
        }
        let sun = CGPoint(x: 216, y: height)
        canvas.fill(frame, with: .radialGradient(
            Gradient(colors: [light.night ? light.haze.opacity(0.35) : light.sun, light.glow.opacity(light.night ? 0.58 : 1),
                              light.glow.opacity(0.25), .clear]),
            center: sun, startRadius: 2, endRadius: 54))
        if light.night {
            nightSky(in: canvas)
        } else {
            canvas.fill(Path(ellipseIn: CGRect(x: 201, y: height - 15, width: 30, height: 30)),
                        with: .color(light.sun))
            // Nuvole filiformi sulla cresta lontana.
            let wisps: [[(CGFloat, CGFloat)]] = [
                [(61,58),(87,55),(93,56),(111,53),(97,57)],
                [(215,62),(232,60),(248,56),(269,56),(286,52),(299,54),(270,59),(252,58)],
                [(231,50),(242,49),(252,46),(259,47),(249,49)]
            ]
            for points in wisps {
                canvas.fill(polygon(points), with: .color(light.sun.opacity(0.47)))
            }
            if light.phase != .day {
                for (x, y, s): (CGFloat, CGFloat, CGFloat) in [(121,46,3.8),(133,41,2.4),(137,48,1.9)] {
                    canvas.fill(polygon([(x-s,y-s*0.6),(x,y-s*0.2),(x+s,y-s*0.9),(x,y+s*0.38)]),
                                with: .color(light.foreground))
                }
            }
        }
        canvas.fill(frame, with: vertical([.black.opacity(0.55), .clear], 5, 37))
    }

    private func nightSky(in canvas: GraphicsContext) {
        let aurora = Path { p in
            p.move(to: CGPoint(x: 0, y: 21))
            p.addCurve(to: CGPoint(x: 286, y: 33), control1: CGPoint(x: 154, y: 69), control2: CGPoint(x: 168, y: 8))
            p.addCurve(to: CGPoint(x: 0, y: 51), control1: CGPoint(x: 180, y: 9), control2: CGPoint(x: 126, y: 98))
            p.closeSubpath()
        }
        canvas.fill(aurora, with: .radialGradient(
            Gradient(colors: [light.glow.opacity(0.65), light.glow.opacity(0.24), .clear]),
            center: CGPoint(x: 157, y: 35), startRadius: 0, endRadius: 94))
        let moon = Path { p in
            p.move(to: CGPoint(x: 216, y: 31))
            p.addCurve(to: CGPoint(x: 230, y: 51), control1: CGPoint(x: 189, y: 34), control2: CGPoint(x: 206, y: 77))
            p.addCurve(to: CGPoint(x: 216, y: 31), control1: CGPoint(x: 216, y: 55), control2: CGPoint(x: 206, y: 43))
            p.closeSubpath()
        }
        canvas.fill(moon, with: .color(light.sun))
        var stars = Path()
        for (x, y, r): (CGFloat, CGFloat, CGFloat) in [
            (26,54,0.6),(53,56,1),(82,52,0.7),(109,54,0.5),(130,41,0.7),(144,34,1.9),
            (154,39,0.6),(163,36,0.6),(185,30,1),(191,37,2.2),(221,34,0.9),(231,30,1.8),
            (232,57,0.8),(240,40,0.9),(246,28,0.5),(280,54,1.8),(303,50,0.6),(335,55,0.8)
        ] {
            if r > 1 {
                stars.addPath(polygon([(x,y-r*1.35),(x+r/4,y-r/4),(x+r,y),(x+r/4,y+r/4),
                                       (x,y+r*1.35),(x-r/4,y+r/4),(x-r,y),(x-r/4,y-r/4)]))
            } else {
                stars.addEllipse(in: CGRect(x: x, y: y, width: r*2, height: r*2))
            }
        }
        canvas.fill(stars, with: .color(.white.opacity(0.95)))
    }

    private func mountains(in canvas: GraphicsContext) {
        // I ghiacciai sono composti da poche facce, illuminate dal lato del sole.
        canvas.fill(polygon([(0,62),(42,71),(72,62),(91,66),(119,52),(145,66),
                                 (195,78),(223,67),(233,68),(257,53),(280,63),(299,56),
                                 (327,64),(360,53),(360,106),(0,106)]),
                    with: vertical([light.ice, light.haze], 50, 81))
        canvas.fill(polygon([(54,88),(104,65),(120,69),(148,48),(156,49),(177,30),
                                 (194,49),(200,52),(217,70),(226,67),(252,79),(277,90)]),
                    with: vertical([light.sky, light.shadow, light.foreground], 30, 94))
        canvas.fill(polygon([(177,30),(194,49),(200,52),(217,70),(226,67),(253,80),
                                 (220,78),(184,59),(189,66),(176,54),(171,59),(179,44),(174,42)]),
                    with: vertical([light.snow, light.ice, light.shadow], 31, 78))
        canvas.fill(polygon([(143,57),(160,44),(177,30),(173,40),(164,45),(163,43),(156,51),(155,48)]),
                    with: .color(light.ice))
        canvas.fill(polygon([(164,42),(177,30),(194,49),(186,43),(189,50),(178,37),(174,43),(177,32),(168,41),(170,37)]),
                    with: .color(light.snow))
        canvas.fill(polygon([(94,84),(124,64),(143,56),(155,42),(169,61),(177,64),(191,81),(208,87)]),
                    with: vertical([light.shadow, light.foreground], 42, 87))
        canvas.fill(polygon([(137,61),(155,42),(169,61),(178,66),(166,62),(157,54),(160,61),(152,53)]),
                    with: vertical([light.snow, light.ice], 42, 65))
    }

    private func lake(in canvas: GraphicsContext) {
        canvas.fill(Path(CGRect(x: 0, y: 84, width: 360, height: 22)),
                    with: vertical([light.haze, light.shadow, light.foreground], 84, 107))
        for n in 0..<10 {
            let w = CGFloat(21 - n) * (n.isMultiple(of: 3) ? 1 : 0.48)
            let x = 216 + CGFloat((n * 7) % 13) - 6 - w / 2
            canvas.fill(Path(CGRect(x: x, y: 84 + CGFloat(n) * 1.75, width: w, height: 0.9)),
                        with: .color(light.sun.opacity(1 - Double(n) / 12)))
        }
        canvas.fill(polygon([(0,65),(40,62),(85,75),(111,73),(146,82),(195,85),(118,92),(0,96)]),
                    with: .color(light.shadow))
        canvas.fill(polygon([(360,62),(307,69),(293,64),(272,76),(259,72),(219,86),(283,91),(360,101)]),
                    with: .color(light.shadow))
        var pines = Path()
        for i in 0..<42 {
            let x = CGFloat(i) * 8.8
            let edge = abs(x - 188) / 188
            guard edge > 0.3, !(270...286).contains(x) else { continue }
            let base = 100 - edge * 24
            let h = edge * CGFloat(7 + (i * 13) % 23)
            let w = h * 0.22
            pines.addPath(polygon([(x,base-h),(x-w*0.7,base-h*0.46),(x-w*0.4,base-h*0.49),
                                      (x-w,base),(x+w,base),(x+w*0.4,base-h*0.49),(x+w*0.7,base-h*0.46)]))
        }
        canvas.fill(pines, with: .color(light.foreground))
        // Sul lago, una piccola luce al Campo Base.
        canvas.fill(polygon([(267,80),(276,73),(282,73),(289,80),(287,80),
                             (287,92),(269,92),(269,80)]), with: .color(light.foreground))
        canvas.fill(polygon([(266,80),(276,72),(283,72),(290,80),(281,79),(276,74)]), with: .color(light.snow))
        for x: CGFloat in [273, 277, 283] {
            canvas.fill(Path(CGRect(x: x, y: 81, width: 1.9, height: 2.6)),
                        with: .color(.sunshine))
        }
        canvas.fill(polygon([(0,69),(50,79),(94,83),(161,96),(121,98),(204,106),
                                 (263,94),(240,92),(314,80),(360,71),(360,106),(0,106)]),
                    with: vertical([light.foreground, .black], 80, 110))
    }
}

// Il quadrante sorge dietro il profilo delle cime: lo stesso segno anche nell'isola minima.
private struct PeakWatch: View {
    let light: AlpineLight

    var body: some View {
        Canvas { canvas, size in
            canvas.scaleBy(x: size.width / 32, y: size.height / 26)
            func ridge(_ coordinates: [(CGFloat, CGFloat)], _ color: Color) {
                canvas.fill(polygon(coordinates), with: .color(color))
            }
            let dial = light.night ? light.sun : Color.sunshine
            canvas.fill(Path(roundedRect: CGRect(x: 12, y: 0, width: 7, height: 2.5), cornerRadius: 1.25),
                        with: .color(dial))
            canvas.fill(Path(ellipseIn: CGRect(x: 5, y: 4, width: 21, height: 21)), with: .color(dial))
            canvas.stroke(Path { path in
                path.move(to: CGPoint(x: 15.5, y: 7))
                path.addLine(to: CGPoint(x: 15.5, y: 14))
                path.addLine(to: CGPoint(x: 20, y: 10))
            }, with: .color(.black), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ridge([(0,23),(11,9),(17,16),(22,11),(32,24),(12,26)], .black)
            ridge([(0,25),(11,12),(21,25)], light.night ? light.glow : Color(rgb: 0x4DCBFF))
            ridge([(11,12),(22,25),(14,25)], light.sky)
            ridge([(6,18),(11,12),(17,19),(11,16),(10,19),(9,17)], .white)
            ridge([(14,25),(22,14),(32,25)], light.ice)
            ridge([(22,14),(32,25),(24,25)], light.sky)
            ridge([(19,18),(22,14),(27,19),(22,17),(22,19)], .white)
        }
        .aspectRatio(32/26, contentMode: .fit)
        .accessibilityLabel("Monte Ore")
    }
}

private struct ActiveDuration: View {
    let timer: TimerState

    var body: some View {
        Text(timer.startedAt, style: .timer)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

private struct StopButton: View {
    let timer: TimerState
    let stale: Bool

    private var label: some View {
        HStack(spacing: 7) {
            Image(systemName: "stop.fill").font(.system(size: 12, weight: .heavy))
            Text("Ferma").font(.system(size: 15, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.black)
        .frame(width: 98, height: 44)
        .background {
            Capsule()
                .fill(LinearGradient(colors: [Color(rgb: 0xFFF579), .sunshine, Color(rgb: 0xFFB914)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(0.42), radius: 5, y: 2)
        }
        .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 0.7))
        .contentShape(Capsule())
    }

    var body: some View {
        Group {
            if stale || Date() >= timer.confirmAfter {
                Link(destination: timer.confirmationURL) { label }
            } else {
                Button(intent: StopMonteOreTimer(intervalID: timer.intervalID)) { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ferma \(timer.projectName)")
    }
}

private struct Heading: View {
    let light: AlpineLight
    let otherCount: Int

    var body: some View {
        HStack(spacing: 5) {
            PeakWatch(light: light).frame(width: 27, height: 22).accessibilityHidden(true)
            if otherCount < 100 {
                Text("MONTE\nORE")
                    .font(.system(size: 9, weight: .black, design: .rounded)).tracking(0.75)
                    .foregroundStyle(.white)
                    .fixedSize()
                    .accessibilityLabel("Monte Ore")
            }
            if otherCount > 0 {
                Text("+\(otherCount)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.sunshine)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 5)
                    .frame(height: 20)
                    .background(Color.sunshine.opacity(0.17), in: Capsule())
                    .accessibilityLabel(otherCount == 1 ? "Un altro cronometro" : "Altri \(otherCount) cronometri")
            }
        }
        .frame(height: 28)
    }
}

private struct Details: View {
    let timer: TimerState
    let stale: Bool
    let light: AlpineLight
    var island: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    if let rgb = timer.labelRGB {
                        Circle().fill(Color(rgb: rgb))
                            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
                            .frame(width: 10, height: 10)
                    }
                    Text(timer.projectName)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.76)
                        .truncationMode(.middle)
                }
                Text("Dalle \(timer.startedAt, format: .dateTime.hour().minute().locale(Locale(identifier: "it_IT")))")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.85), radius: 4, y: 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            StopButton(timer: timer, stale: stale)
        }
        .padding(.horizontal, island ? 9 : 21)
        .padding(.top, 4)
        .frame(height: 106, alignment: .top)
        .background { AlpinePanorama(light: light) }
    }
}

@main
struct MonteOreLive: Widget {
    // Due spazi uguali tengono il simbolo e le cifre fuori dal ritaglio centrale
    // anche durante la prima apertura, prima che l'isola si espanda.
    private let compactWidth: CGFloat = 56

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MonteOreAttributes.self) { context in
            let timer = context.state
            let light = AlpineLight.at(timer.startedAt)
            VStack(spacing: 0) {
                HStack {
                    Heading(light: light, otherCount: timer.otherCount)
                    ActiveDuration(timer: timer)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.sunshine)
                }
                .padding(.top, 10)
                .padding(.horizontal, 21)
                Details(timer: timer, stale: context.isStale, light: light)
            }
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.sunshine)
            .widgetURL(MonteOreAttributes.timersURL)
        } dynamicIsland: { context in
            let timer = context.state
            let light = AlpineLight.at(timer.startedAt)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Heading(light: light, otherCount: timer.otherCount)
                        .padding(.leading, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ActiveDuration(timer: timer)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .frame(width: 102, height: 28, alignment: .trailing)
                        .foregroundStyle(Color.sunshine)
                        .padding(.trailing, 9)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Details(timer: timer, stale: context.isStale, light: light, island: true)
                }
            } compactLeading: {
                PeakWatch(light: light).frame(width: 27, height: 22)
                    .frame(width: compactWidth, height: 24)
            } compactTrailing: {
                ActiveDuration(timer: timer)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .frame(width: 46)
                    .frame(width: compactWidth, height: 24, alignment: .trailing)
                    .foregroundStyle(Color.sunshine)
            } minimal: {
                PeakWatch(light: light).frame(width: 22, height: 18)
            }
            .contentMargins([.horizontal, .bottom], 13, for: .expanded)
            .keylineTint(light.ice)
            .widgetURL(MonteOreAttributes.timersURL)
        }
    }
}
