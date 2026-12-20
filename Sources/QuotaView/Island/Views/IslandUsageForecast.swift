import SwiftUI

struct IslandUsageNoticeView: View {
    let notice: IslandUsageNotice
    let copy: AppCopy

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: notice.kind == .low ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.kind == .low ? Color.orange : Color.green)
            Text(notice.title(copy)).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12).frame(height: 32).fixedSize()
        .modifier(IslandNativeBackdropMaterial(shape: Capsule(), solidTint: Color(white: 0.12)))
        .accessibilityElement(children: .combine)
    }
}

struct IslandUsageForecast: View {
    let insights: IslandUsageInsights
    let source: IslandUsageSource
    let now: Date
    let copy: AppCopy
    @ObservedObject var preferences: IslandUsagePreferences
    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandDetailDuration) private var duration
    private let secondary = Color.islandInk(Color(white: 0.84))

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(source.windows.indices, id: \.self) { index in
                if index > 0 { Divider() }
                row(source.windows[index])
            }
            if preferences.forecastEnabled {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: duration)) { showsDetails.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showsDetails ? "chevron.up" : "chevron.down")
                        Text(showsDetails ? copy.text("收起预测详情", "Hide forecast details")
                                          : copy.text("展开预测详情", "Show forecast details"))
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(secondary)
            }
        }
        .font(.system(size: 11)).monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ window: CodexQuotaWindowPresentation) -> some View {
        // The board clock has minute precision. Use the actual read if it is newer.
        let date = max(now, source.updatedAt ?? now)
        let result = insights.history.forecast(for: source, window: window, now: date)
        let previous = insights.history.lastNotice(for: source, window: window)
        let daily = preferences.forecastEnabled
            ? insights.history.dailyUsage(for: source, window: window, now: date) : nil
        let pace = preferences.forecastEnabled ? result.pace(daily: daily) : nil
        let color = tint(pace)
        let hint = preferences.forecastEnabled ? explanation(result) : ""

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(window.quotaTitle(copy: copy)).fontWeight(.medium)
                if preferences.forecastEnabled {
                    Image(systemName: "info.circle")
                        .foregroundStyle(secondary)
                        .padding(3).contentShape(Rectangle()).help(hint)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                if preferences.alertsEnabled, source.isCurrent, window.resetsAt.map({ $0 > date }) == true,
                   source.accountKey != nil, window.remainingPercent <= preferences.threshold {
                    Text(copy.text("额度偏低", "Low quota")).foregroundStyle(Color.islandInk(.orange))
                }
                if let pace {
                    status(pace, exhausted: result.state == .exhausted)
                        .fontWeight(.semibold).foregroundStyle(Color.islandInk(color))
                }
            }
            if preferences.forecastEnabled {
                if let daily {
                    let change = "\(daily.initial)% → \(daily.remaining)%"
                    let used = points(Double(daily.actual))
                    let budget = points(daily.recommended)
                    let limit = daily.endsAtReset
                        ? copy.text("重置前建议用量 \(budget)", "Budget until reset \(budget)")
                        : copy.text("今日建议用量 \(budget)", "Daily budget \(budget)")
                    pair(copy.text("今日用量 \(used)", "Used today \(used)") + "  ·  " + limit,
                         copy.text("剩余 \(change)", "Remaining \(change)"), accent: .white)
                    budgetBar(daily.progress, color: color)
                    if showsDetails || pace == .atRisk || result.state == .exhausted {
                        // A fast trend can put the reset at risk even with room in today's budget.
                        let balanceColor = pace == .atRisk && daily.balance > 0 ? Color.white : color
                        pair(balanceText(daily), outlook(result), accent: balanceColor)
                    }
                } else {
                    Text(outlook(result)).foregroundStyle(secondary)
                }
            } else if result.state == .accountUnknown || result.state == .resetUnknown || result.state == .stale {
                Text(copy.text("无法核对账号或当前窗口，提醒已暂停。", "Alerts paused until the account and window can be verified."))
                    .foregroundStyle(secondary)
            }
            if showsDetails && preferences.forecastEnabled {
                Text(hint).foregroundStyle(secondary)
            }
            if preferences.alertsEnabled, let previous, showsDetails || !preferences.forecastEnabled {
                let status = previous.kind == .low ? copy.text("已提醒额度偏低", "Low quota alert")
                    : copy.text("已提醒额度恢复", "Recovery alert")
                Text(status + " · " + previous.observedAt.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint)
    }

    private func pair(_ leading: String, _ trailing: String, accent: Color) -> some View {
        let left = Text(leading).foregroundStyle(Color.islandInk(accent)).fontWeight(.medium)
        let right = Text(trailing).foregroundStyle(secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                left.fixedSize()
                Spacer(minLength: 6)
                right.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) { left; right }
        }
    }

    private func budgetBar(_ fraction: Double, color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(Color(white: 0.27))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * CGFloat(fraction))
                }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }

    private func tint(_ pace: IslandUsageForecastResult.Pace?) -> Color {
        switch pace {
        case .normal: return .green
        case .fast: return .orange
        case .atRisk: return .red
        case nil: return secondary
        }
    }

    @ViewBuilder private func status(_ pace: IslandUsageForecastResult.Pace, exhausted: Bool) -> some View {
        switch pace {
        case .normal:
            Label(copy.text("用量正常", "On track"), systemImage: "checkmark.circle.fill")
        case .fast:
            Label(copy.text("消耗偏快", "Above budget"), systemImage: "gauge.with.dots.needle.67percent")
        case .atRisk:
            Label(exhausted ? copy.text("额度已耗尽", "Quota exhausted") : copy.text("可能提前耗尽", "May run out before reset"),
                  systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func points(_ number: Double) -> String {
        let value = number > 0 && number < 0.1 ? "<0.1" : number.formatted(.number.precision(.fractionLength(0...1))
            .locale(Locale(identifier: copy.language.localeIdentifier)))
        return copy.text("\(value) 个百分点", "\(value) pp")
    }

    private func balanceText(_ daily: IslandUsageHistory.DailyUsage) -> String {
        let balance = daily.balance
        let value = points(abs(balance))
        if balance < 0 { return copy.text("超出建议 \(value)", "Over budget by \(value)") }
        if balance == 0 { return copy.text("已达建议用量", "Budget used up") }
        return daily.endsAtReset
            ? copy.text("重置前建议还可用 \(value)", "\(value) left in budget until reset")
            : copy.text("今日建议还可用 \(value)", "\(value) left in today’s budget")
    }

    private func outlook(_ result: IslandUsageForecastResult) -> String {
        switch result.state {
        case .stale: return copy.text("数据已过期，等待刷新", "Out of date. Waiting for refresh")
        case .expired: return copy.text("窗口已到期，等待刷新", "Window ended. Waiting for refresh")
        case .accountUnknown: return copy.text("无法核对账号，暂不预测", "Account unverified. No forecast")
        case .resetUnknown: return copy.text("重置时间未知，暂不预测", "Reset time unknown. No forecast")
        case .sampling, .unchanged, .singleDecrease: return copy.text("采样中", "Collecting readings")
        case .exhausted: return copy.text("等待额度恢复", "Waiting for quota to recover")
        case .measured:
            guard let hourly = result.hourly else { return copy.text("采样中", "Collecting readings") }
            let rate = points(hourly)
            let trend = copy.text("每小时约 \(rate)", "About \(rate)/h")
            return result.depletion == nil
                ? copy.text("预计可撑到重置", "Expected to last until reset") + " · " + trend
                : trend
        }
    }

    private func explanation(_ result: IslandUsageForecastResult) -> String {
        let daily = copy.text(
            "今日用量取同一账号、同一窗口当天首末读数之差。建议量从首条读数起均摊至重置，包含已用部分。",
            "Usage compares today’s first and latest readings for this account and window. The budget spreads the initial balance until reset and includes usage so far.")
        let trend = copy.text(
            "连续采样至少 5 分钟、观察到两次下降后，结合近期和较长时段的速度估算。进度条表示已用量占建议量的比例。",
            "Estimates blend recent and longer-term rates after at least 5 minutes and two decreases. The bar shows how much of the budget has been used.")
        let detail: String
        switch result.state {
        case .unchanged: detail = copy.text("近期读数未变。", "Recent readings are unchanged.")
        case .singleDecrease: detail = copy.text("近期只观察到一次下降。", "Only one decrease observed so far.")
        case .measured:
            detail = result.span.map { copy.text("连续观测 \(copy.quotaDuration($0))。", "Observed for \(copy.quotaDuration($0)).") } ?? ""
        default: detail = ""
        }
        return [daily, trend, detail].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
