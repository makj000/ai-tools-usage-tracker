#!/usr/bin/env node
const assert = require("assert");
const fs = require("fs");
const path = require("path");

let passed = 0;
let failed = 0;

function test(name, fn) {
  try {
    fn();
    passed += 1;
    console.log(`  PASS  ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`  FAIL  ${name}`);
    console.log(`        ${error.message}`);
  }
}

function hoverProviderMetricLabel(sectionTitle, metricLabel) {
  const providerWidth = 8;
  if (sectionTitle.length >= providerWidth) return `${sectionTitle} ${metricLabel}`;
  return sectionTitle + " ".repeat(providerWidth - sectionTitle.length) + metricLabel;
}

const sourcePath = path.join(__dirname, "..", "Sources", "main.swift");
const source = fs.readFileSync(sourcePath, "utf8");

console.log("\nmenubar hover layout");

test("aligns Claude and Codex metric words in the hover label column", () => {
  const claudeWeekly = hoverProviderMetricLabel("Claude", "weekly");
  const codexWeekly = hoverProviderMetricLabel("Codex", "weekly");
  const claudeFiveHour = hoverProviderMetricLabel("Claude", "5 hour");
  const codexFiveHour = hoverProviderMetricLabel("Codex", "5 hour");

  assert.strictEqual(claudeWeekly, "Claude  weekly");
  assert.strictEqual(codexWeekly, "Codex   weekly");
  assert.strictEqual(claudeWeekly.indexOf("weekly"), codexWeekly.indexOf("weekly"));
  assert.strictEqual(claudeFiveHour.indexOf("5 hour"), codexFiveHour.indexOf("5 hour"));
});

test("keeps Fable 5 short and unprefixed in the hover summary", () => {
  assert.match(source, /return "Fable 5"/);
  assert.doesNotMatch(source, /return "\s+Fable 5"/);
  assert.doesNotMatch(source, /return "Claude Fable 5"/);
});

test("keeps metric hover rows structured instead of parsing padded strings", () => {
  assert.match(source, /struct HoverMetricRow/);
  assert.match(source, /case metric\(HoverMetricRow\)/);
  assert.doesNotMatch(source, /normalizeHoverLine/);
});

test("uses the long one-click menu content for mouseover", () => {
  assert.match(source, /func hoverMenuRows\(target: AppDelegate\) -> \[HoverRow\]/);
  assert.match(source, /let group = controller\.hoverMenuRows\(target: self\)/);
  assert.doesNotMatch(source, /let group = controller\.hoverSummaryLines\(\)/);
  assert.match(source, /rows\.append\(\.text\("Version: \\\(AppVersion\.current\)", nil\)\)/);
  assert.match(source, /\.button\(\s*title: hoverRefreshInFlight \? "Refreshing…" : "Refresh",\s*tint: hoverRefreshInFlight \? \.secondaryLabelColor : nil\s*\)/);
  assert.match(source, /\.button\(title: "Restart", tint: nil\)/);
  assert.strictEqual((source.match(/\.button\(title: "Restart", tint: nil\)/g) || []).length, 1);
  assert.strictEqual((source.match(/\.button\(title: "Restart", tint: \.systemRed\)/g) || []).length, 1);
  assert.match(source, /\.slider\(label: "Width", value: Double\(barItemWidth\), minValue: 10, maxValue: 120\)/);
  assert.match(source, /\.button\(title: "Quit", tint: nil\)/);
});

test("gives the hover Refresh button an immediate click cue and a stuck-flag safety net", () => {
  assert.match(source, /private var hoverRefreshInFlight = false/);
  assert.match(source, /guard !hoverRefreshInFlight else \{ return \}/);
  assert.match(source, /hoverRefreshInFlight = true/);
  assert.match(source, /private func clearHoverRefreshFlagIfIdle\(\)/);
  assert.match(source, /DispatchQueue\.main\.asyncAfter\(deadline: \.now\(\) \+ 5, execute: resetItem\)/);
});

test("renders the bar-width control as a real slider, not a placeholder label", () => {
  // Regression test: the 2026-07-15 hover-panel migration (8c3d8e7) swapped the
  // click-menu's NSSlider for a dead `.text("Width", nil)` row that had no control
  // attached, silently dropping the width adjuster from the mouseover panel.
  assert.doesNotMatch(source, /rows\.append\(\.text\("Width", nil\)\)/);
  assert.match(source, /case slider\(label: String, value: Double, minValue: Double, maxValue: Double, onChange: \(CGFloat\) -> Void\)/);
  assert.match(source, /case \.slider\(let label, let value, let minValue, let maxValue, let onChange\):/);
  assert.match(source, /HoverSliderLineView\(label: label, value: value, minValue: minValue, maxValue: maxValue, onChange: onChange\)/);
  assert.match(source, /final class HoverSliderLineView: NSView/);
  assert.match(source, /let slider = NSSlider\(value: value, minValue: minValue, maxValue: maxValue, target: self, action: #selector\(sliderChanged\(_:\)\)\)/);
  assert.match(source, /private func applyBarWidth\(_ newWidth: CGFloat\)/);
});

test("shows provider colors in mouseover text", () => {
  assert.match(source, /case header\(String, NSColor\)/);
  assert.match(source, /case text\(String, NSColor\?\)/);
  assert.match(source, /case button\(title: String, tint: NSColor\?, action: \(\) -> Void\)/);
  assert.match(source, /var rows: \[HoverRow\] = \[\.header\(sectionTitle, theme\.tint\)\]/);
  assert.match(source, /appendMenuItem\(primaryMenuItem, to: &rows, tint: theme\.tint\)/);
  assert.match(source, /appendMenuItem\(openUsageMenuItem, to: &sideRows, tint: theme\.tint\)/);
  assert.match(source, /HoverTextLineView\(text: text, isHeader: true, tint: tint\)/);
  assert.match(source, /HoverTextLineView\(text: text, tint: tint\)/);
  assert.match(source, /HoverButtonLineView\(title: title, tint: tint, action: action\)/);
  assert.match(source, /stripe\.layer\?\.backgroundColor = tint\.cgColor/);
});

test("uses default text color for untinted hover buttons", () => {
  assert.match(source, /let color = tint \?\? \.labelColor/);
  assert.doesNotMatch(source, /let color = tint \?\? \.controlAccentColor/);
});

test("underlines hover buttons so links are distinguishable from plain text at a glance", () => {
  assert.match(source, /\.underlineStyle: NSUnderlineStyle\.single\.rawValue/);
  // Plain (non-clickable) hover rows must not pick up the same treatment.
  const textLineViewMatch = source.match(/final class HoverTextLineView: NSView \{[\s\S]*?\n\}/);
  assert.ok(textLineViewMatch, "HoverTextLineView class not found");
  assert.doesNotMatch(textLineViewMatch[0], /underlineStyle/);
});

test("does not attach the old single-click dropdown to the status item", () => {
  assert.match(source, /private var menuModel: NSMenu\?/);
  assert.match(source, /menuModel = menu/);
  assert.doesNotMatch(source, /statusItem\.menu = menu/);
});

test("renders actionable hover rows as buttons", () => {
  assert.match(source, /final class HoverButtonLineView: NSView/);
  assert.match(source, /override func mouseUp\(with event: NSEvent\)/);
  assert.match(source, /case \.button\(let title, let tint, let action\):/);
  assert.match(source, /appendMenuItem\(openUsageMenuItem, to: &sideRows, tint: theme\.tint\) \{ \[weak self\] in self\?\.openUsagePage\(\) \}/);
  assert.match(source, /appendMenuItem\(apiCreditMenuItem, to: &sideRows, tint: theme\.tint\) \{ \[weak self\] in self\?\.openApiCredit\(\) \}/);
  assert.match(source, /appendMenuItem\(apiBillingMenuItem, to: &sideRows, tint: theme\.tint\) \{ \[weak self\] in self\?\.openApiBilling\(\) \}/);
});

test("makes hover text rows selectable for copying", () => {
  assert.match(source, /private func makeSelectableLabel\(_ text: String\) -> NSTextField/);
  assert.match(source, /label\.isSelectable = true/);
  assert.match(source, /label\.isEditable = false/);
  assert.match(source, /label\.isBordered = false/);
  assert.match(source, /label\.drawsBackground = false/);
  assert.match(source, /let label = makeSelectableLabel\(row\.label\)/);
  assert.match(source, /let value = makeSelectableLabel\(row\.value\)/);
  assert.match(source, /let suffix = makeSelectableLabel\(row\.suffix\)/);
  assert.match(source, /self\.label = makeSelectableLabel\(text\)/);
});

test("makes weekly spark caption text selectable for copying", () => {
  assert.match(source, /private let headlineLabel = makeSelectableLabel\(""\)/);
  assert.match(source, /private let subLabel = makeSelectableLabel\(""\)/);
  assert.match(source, /headlineLabel\.stringValue = caption\.headline/);
  assert.match(source, /subLabel\.stringValue = caption\.sub/);
  assert.match(source, /headlineLabel\.frame = NSRect\(x: 0, y: 0, width: Self\.contentWidth, height: 20\)/);
  assert.match(source, /subLabel\.frame = NSRect\(x: 0, y: 20, width: Self\.contentWidth, height: 16\)/);
  assert.doesNotMatch(source, /drawText\(headlineText/);
  assert.doesNotMatch(source, /drawText\(subText/);
});

test("labels weekly spark projection and reset times clearly", () => {
  assert.match(source, /Projected limit reached:/);
  assert.match(source, /Reset:/);
  assert.match(source, /Projected to stay under the limit/);
  assert.doesNotMatch(source, /at this pace, ~/);
  assert.doesNotMatch(source, /won't hit the ceiling first/);
});

test("shows the Claude API-to-subscription switch note", () => {
  assert.match(source, /private var subscriptionSwitchMenuItem: NSMenuItem\?/);
  assert.match(source, /sectionTitle == "Claude"/);
  assert.match(source, /switch from api to subscription: rm ~\/\.config\/anthropic\/credentials\/default\.json then do claude logout/);
  assert.match(source, /appendMenuItem\(subscriptionSwitchMenuItem, to: &sideRows, tint: theme\.tint\)/);
});

test("closes mouseover after leaving both the menu bar and popover", () => {
  assert.match(source, /popover\.behavior = \.applicationDefined/);
  assert.match(source, /barView\.onMouseExited = \{ \[weak self\] in self\?\.scheduleHideUsageHover\(\) \}/);
  assert.match(source, /final class HoverTrackingView: NSView/);
  assert.match(source, /onMouseEntered: \{ \[weak self\] in self\?\.cancelHideUsageHover\(\) \}/);
  assert.match(source, /onMouseExited: \{ \[weak self\] in self\?\.scheduleHideUsageHover\(\) \}/);
  assert.match(source, /func scheduleHideUsageHover\(\)/);
  assert.match(source, /asyncAfter\(deadline: \.now\(\) \+ 0\.35, execute: workItem\)/);
});

test("polls the pointer position so missed mouse-exit events still close the mouseover", () => {
  assert.match(source, /private var hoverMousePollTimer: Timer\?/);
  assert.match(source, /private func startHoverMousePolling\(\)/);
  assert.match(source, /Timer\(timeInterval: 0\.1, repeats: true\)/);
  assert.match(source, /RunLoop\.main\.add\(timer, forMode: \.common\)/);
  assert.match(source, /let mouseLocation = NSEvent\.mouseLocation/);
  assert.match(source, /buttonFrame\.contains\(mouseLocation\)/);
  assert.match(source, /popoverWindow\.frame\.contains\(mouseLocation\)/);
  assert.match(source, /guard !self\.isMouseInsideUsageHover\(\) else \{ return \}/);
  assert.match(source, /private func stopHoverMousePolling\(\)/);
});

test("closes mouseover when Escape is pressed", () => {
  assert.match(source, /NSPopoverDelegate/);
  assert.match(source, /private var hoverKeyMonitor: Any\?/);
  assert.match(source, /NSEvent\.addLocalMonitorForEvents\(matching: \.keyDown\)/);
  assert.match(source, /event\.keyCode == 53/);
  assert.match(source, /event\.charactersIgnoringModifiers == "\\u\{1b\}"/);
  assert.match(source, /self\?\.closeUsageHover\(\)/);
  assert.match(source, /func popoverDidClose\(_ notification: Notification\)/);
  assert.match(source, /NSEvent\.removeMonitor\(hoverKeyMonitor\)/);
});

test("keeps value text in a fixed right-aligned column", () => {
  assert.match(source, /label\.frame = NSRect\(x: 0, y: 1, width: 132, height: 18\)/);
  assert.match(source, /value\.alignment = \.right/);
  assert.match(source, /value\.frame = NSRect\(x: 138, y: 1, width: 70, height: 18\)/);
  assert.match(source, /suffix\.frame = NSRect\(x: 214, y: 1, width: 122, height: 18\)/);
  assert.match(source, /NSSize\(width: 336, height: 20\)/);
  assert.match(source, /NSSize\(width: 420, height: 20\)/);
});

test("sizes the hover popover from the stack's real fitting height, not a per-row guess", () => {
  // Regression test: a flat `rows.count * 24 + 20` estimate assumed every
  // row was a plain ~24pt line. It silently mis-sized the popover the
  // moment a row (like the weeklySpark chart) had a real, very different
  // height — NSStackView redistributed the gap unevenly, leaving empty
  // space in one row and clipped/overlapping content in another.
  assert.match(source, /stack\.fittingSize/);
  assert.doesNotMatch(source, /rows\.count \* 24 \+ 20/);
});

test("surfaces Codex reset detection in menu and hover rows", () => {
  assert.match(source, /let resetDetected: Bool\?/);
  assert.match(source, /usage reset detected/);
  assert.match(source, /left, reset detected/);
  assert.match(source, /used \(reset detected\)/);
});

test("anchors weekly spark day ticks to LA calendar midnights", () => {
  assert.match(source, /startOfWindowDay = laCalendar\.startOfDay\(for: windowStartDate\)/);
  assert.match(source, /calendarDayTicks: \[\(epoch: Double, labelDate: Date\)\]/);
  assert.match(source, /laCalendar\.date\(byAdding: \.day, value: 1, to: tickDate\)/);
  assert.doesNotMatch(source, /var day: CGFloat = 0[\s\S]*?day \+= 24/);
});

test("projects weekly exhaustion assuming no usage 12am-8am LA, not an inferred day/night rhythm", () => {
  assert.match(source, /let nightStartHour = 0/);
  assert.match(source, /let nightEndHour = 8 \/\/ exclusive/);
  assert.match(source, /func isNightHour\(_ epoch: Double\) -> Bool/);
  assert.match(source, /hod >= nightStartHour && hod < nightEndHour/);
  assert.match(source, /let stepRate = isNightHour\(stepEpoch\) \? 0 : daytimeRate \* pctScale/);
  // Regression: an earlier version inferred the day/night rhythm from the
  // window's own history (a flat recent-hours average, then a data-driven
  // hour-of-day profile) — both got fooled by sparse or noisy data right
  // after a weekly reset. A fixed assumption sidesteps that entirely.
  assert.doesNotMatch(source, /let lookback = min\(24, nowIdx\)/);
  assert.doesNotMatch(source, /var hourlyProfile/);
  assert.doesNotMatch(source, /profilePriorWeight/);
});

test("draws future night bands for every 12am-8am LA stretch in the projection region", () => {
  assert.match(source, /Future night bands/);
  assert.match(source, /var futureRestRuns: \[\(CGFloat, CGFloat\)\] = \[\]/);
  assert.match(source, /if isNightHour\(stepEpoch\) \{/);
  // Dashed, not solid, so a projected band reads differently from an
  // observed one drawn with the same fill/stroke colors above it.
  assert.match(source, /setDashed\(band, \[3, 2\]\)/);
});

test("draws the exhaustion projection as a night-flat / day-sloped staircase, not one straight line", () => {
  // Regression: the dashed projection line was a single straight segment
  // from "now" to the ceiling, so it kept sloping upward through the
  // assumed-idle night hours even though the underlying math (and the gray
  // night bands) already treat those hours as zero usage.
  assert.match(source, /var projectionSteps: \[\(hours: Double, consumed: Double\)\] = \[\(0, 0\)\]/);
  assert.match(source, /projectionSteps\.append\(\(Double\(step\), consumed\)\)/);
  assert.match(source, /for \(i, step\) in projectionSteps\.enumerated\(\)/);
  assert.doesNotMatch(source, /proj\.line\(to: NSPoint\(x: exhaustX, y: y\(1\)\)\)/);
});

test("draws the projection line whenever there's a traced pace, not only when exhaustion is projected", () => {
  // Regression: projectionSteps already traces the staircase out to reset
  // even when the account's pace would never hit the ceiling before then,
  // but drawing was gated on hoursToExhaustion.isFinite — which stays
  // infinite in exactly that case, so light-usage accounts (e.g. Claude at
  // a few percent used) got no projection line drawn at all.
  assert.match(source, /if projectionSteps\.count > 1 \{/);
  assert.doesNotMatch(source, /if hoursToExhaustion\.isFinite \{\s*\n\s*let proj = NSBezierPath/);
});

test("fills the hover popover with an opaque background so text stays readable over dark windows", () => {
  const viewMatch = source.match(/final class HoverTrackingView: NSView \{[\s\S]*?\n\}/);
  assert.ok(viewMatch, "HoverTrackingView class not found");
  assert.match(viewMatch[0], /override var wantsUpdateLayer: Bool \{ true \}/);
  assert.match(viewMatch[0], /layer\?\.backgroundColor = NSColor\.textBackgroundColor\.cgColor/);
  assert.match(source, /container\.wantsLayer = true/);
});

test("shows the remaining usage limit resets for Claude and Codex from the shared credits file", () => {
  assert.match(source, /let resets: \[String: Resets\]\?/);
  assert.match(source, /resetsKey: "claude",\s*\n\s*resetsURL: Self\.claudeCreditsURL/);
  assert.match(source, /resetsKey: "codex",\s*\n\s*resetsURL: Self\.claudeCreditsURL/);
  assert.match(source, /appendMenuItem\(resetsMenuItem, to: &sideRows, tint: theme\.tint\) \{ \[weak self\] in self\?\.openUsagePage\(\) \}/);
  assert.match(source, /"Resets: none left"/);
  // Expired entries must be filtered so a stale "next expires" date never shows.
  assert.match(source, /filter\(\{ \$0 > now\.timeIntervalSince1970 \}\)\.min\(\)/);
});

test("includes Antigravity as a first-class 5h + weekly provider in the menu bar", () => {
  assert.match(source, /antigravityDataURL[\s\S]*?\.gemini\/antigravity-cli\/antigravity-tracker-menubar\.json/);
  assert.match(source, /antigravityBuildScriptURL = repoRootURL\.appendingPathComponent\("antigravity\/scripts\/build\.js"\)/);
  assert.match(source, /openTitle: "Dashboard",\s*\n\s*sectionTitle: "Antigravity"/);
  assert.match(source, /https:\/\/antigravity\.google\.com\/remote\?settingsOpen=true&settingsScreen=General/);
  assert.match(source, /usagePageNote: "Usage page: open link, then click Models in the menu"/);
  assert.match(source, /refreshAntigravityMenubarData\(forceUsage:/);
  assert.match(source, /!claudeBuildInFlight, !codexBuildInFlight, !antigravityBuildInFlight, !deepseekBuildInFlight/);
});

test("draws pure opaque white icon cards with colored borders so wallpaper never bleeds through", () => {
  const providerDraw = source.match(/private func drawProvider\([\s\S]*?\n    \}\n\n    private func barFillColor/);
  assert.ok(providerDraw, "drawProvider method not found");
  assert.match(providerDraw[0], /NSColor\.white\.setFill\(\)/);
  assert.match(providerDraw[0], /provider\.theme\.tint\.withAlphaComponent\(1\.0\)\.setStroke\(\)/);
  assert.match(providerDraw[0], /NSColor\(white: 0\.85, alpha: 1\.0\)/);

  const deepseekDraw = source.match(/private func drawDeepSeekClock\([\s\S]*?\n    \}\n\n    private func pacificHourEpoch/);
  assert.ok(deepseekDraw, "drawDeepSeekClock method not found");
  assert.match(deepseekDraw[0], /NSColor\.white\.setFill\(\)/);
  assert.match(deepseekDraw[0], /Self\.deepSeekBorderColor\.setStroke\(\)/);
  assert.doesNotMatch(deepseekDraw[0], /NSColor\.labelColor/);
});

test("keeps last known good provider data on transient JSON decode glitches", () => {
  assert.match(source, /if FileManager\.default\.fileExists\(atPath: dataURL\.path\), let existing = currentData/);
});

test("places Claude API credits, Top up, and Monthly cap on one full-width line below the columns", () => {
  assert.match(source, /var apiCap = "Monthly cap: click to change"/);
  assert.match(source, /apiCap = "Monthly cap \$\\\(String\(format: "%.0f", limit\)\)"/);
  assert.match(source, /Self\.creditsBalanceTitle\("API credits", status\?\.api\),\s*\n\s*"Top up",\s*\n\s*apiCap,/);
  assert.match(source, /sectionRows\.append\(apiCreditRows\.count > 1 \? \.line\(apiCreditRows\) : apiCreditRows\[0\]\)/);
});

test("places Claude Usage credits and Top up together on the first row of the usage credit section", () => {
  assert.match(source, /Self\.creditsBalanceTitle\("Usage credits", usage\),\s*\n\s*switchTitle,\s*\n\s*cap,\s*\n\s*"Top up",/);
  assert.match(source, /else if tag == 0 \|\| tag == 3/);
  assert.match(source, /sideRows\.append\(usageCreditHeaderRows\.count > 1 \? \.line\(usageCreditHeaderRows\) : usageCreditHeaderRows\[0\]\)/);
});

test("uses concise Dashboard and Official usage page link titles and puts DeepSeek's link first", () => {
  assert.match(source, /openUsageMenuItem = NSMenuItem\(title: "Official usage page"/);
  assert.doesNotMatch(source, /Open (Claude|Codex|Antigravity) Dashboard/);
  const deepseekSource = fs.readFileSync(path.join(__dirname, "..", "Sources", "DeepSeekStatusController.swift"), "utf8");
  assert.match(deepseekSource, /var sideRows: \[HoverRow\] = \[\s*\n\s*\.button\(title: "Official usage page"/);
  assert.doesNotMatch(deepseekSource, /Open DeepSeek Usage Page/);
});

test("opens the three agent usage pages from the right panel's first row", () => {
  assert.match(source, /var rows: \[HoverRow\] = \[\s*\.line\(\[\.button\(title: "Open all 3 official usage pages", tint: nil\) \{ \[weak self\] in\s*self\?\.controllers\.forEach \{ \$0\.openUsagePage\(\) \}\s*\}, \.button\(title: "Restart", tint: \.systemRed\)/);
  assert.match(source, /usagePageURL: URL\(string: "https:\/\/claude\.ai\/settings\/usage"\)/);
  assert.match(source, /usagePageURL: URL\(string: "https:\/\/chatgpt\.com\/settings\/usage\?tab=overview"\)/);
  assert.match(source, /usagePageURL: URL\(string: "https:\/\/antigravity\.google\.com\/remote\?settingsOpen=true&settingsScreen=General"\)/);
});

test("prefixes the weekly sparkline headline with 'weekly - ' and matches Five Hour font and color", () => {
  assert.match(source, /func fmtDHM\(_ hours: CGFloat\) -> String/);
  assert.match(source, /if days > 0 \{ return "\\\(days\)d \\\(remHours\)h \\\(mins\)m" \}/);
  assert.match(source, /"weekly - \\\(usedPct\)% used — ⚠ exhausts in \\\(fmtDHM\(hoursToExhaustion\)\) · reset in \\\(fmtDHM\(hoursToReset\)\)"/);
  assert.match(source, /"weekly - \\\(usedPct\)% used — ✓ reset in \\\(fmtDHM\(hoursToReset\)\)"/);
  assert.doesNotMatch(source, /— before reset/);
  assert.match(source, /headlineLabel\.font = NSFont\.systemFont\(ofSize: 12\)/);
  assert.match(source, /headlineColor: model\.tint,/);
  assert.doesNotMatch(source, /appendMenuItem\(primaryMenuItem, to: &rows, tint: theme\.tint\)\s*\{/);
});

test("uses a 4-color Google border and Gemini purple tint for Antigravity", () => {
  assert.match(source, /let borderColors: \[NSColor\]\?/);
  assert.match(source, /private func drawFourColorBorder\(in rect: NSRect, colors: \[NSColor\]\)/);
  assert.match(source, /Google Blue \(top-left\)/);
  assert.match(source, /Google Green \(top-right\)/);
  assert.match(source, /Google Yellow \(bottom-right\)/);
  assert.match(source, /Google Red \(bottom-left\)/);
});

test("uses a thick 2.5pt border for all menu bar agent cards and removes accuracy checker UI", () => {
  assert.match(source, /private static let cardBorderWidth: CGFloat = 2\.5/);
  assert.doesNotMatch(source, /struct AccuracyStatus/);
  assert.doesNotMatch(source, /Run accuracy check now/);
  assert.doesNotMatch(source, /accuracyMenuItem/);
});

test("hides the legacy 4 horizontal bars in avatar mode while preserving bars-only mode", () => {
  assert.match(source, /if !avatars\.isEmpty \{[\s\S]*?drawProvider\(x: originX, width: providerWidth, provider: provider, avatar: avatar\)/);
  assert.match(source, /drawDeepSeekClock\(x: originX, width: deepSeekWidth, avatar: avatar\)/);
  assert.doesNotMatch(source, /extraWidth/);
  assert.match(source, /\] \+ \(avatarMode \? \[\] : \[\n\s+\.slider\(label: "Width"/);
  assert.match(source, /let width = Self\.avatarContentWidth\(barHeight: bgRect\.height, scale: avatarScale, showFaces: showFaces\)/);
  assert.match(source, /if let avatar \{\s*\n\s*let layout = avatarLayout\(in: bgRect\)\s*\n\s*drawAgentSprite\(avatar, layout: layout\)\s*\n\s*drawAvatarBars\(layout: layout, provider: provider\)\s*\n\s*\} else \{/);
  assert.match(source, /drawAvatarBorder\(in: bgRect, theme: ProviderTheme\(tint: Self\.deepSeekBorderColor\)\)/);
  assert.doesNotMatch(source, /private func drawAvatar\(/);
});

test("uses full menu bar height with side-only borders, icon toggle buttons, and 7-mood mouseover tooltip", () => {
  assert.match(source, /let bgRect = NSRect\(x: x, y: 0, width: width, height: bounds\.height\)/);
  assert.match(source, /let barH = max\(btn\.bounds\.height, NSStatusBar\.system\.thickness\)/);
  assert.match(source, /symbolName: avatarMode \? "chart\.bar\.fill" : "face\.smiling"/);
  assert.match(source, /toolTip: AgentMood\.legendTooltip/);
  assert.match(source, /\.infoBadge\(title: "Moods", symbolName: "info\.circle", toolTip: AgentMood\.legendTooltip\)/);
  assert.match(source, /final class HoverTooltipPanel/);
  assert.match(source, /let minX = screenFrame\.minX \+ 8/);
  assert.doesNotMatch(source, /max\(8, min\(anchorOnScreen\.minX/);
  assert.match(source, /allowsToolTipsWhenApplicationIsInactive = true/);
  const moodSource = fs.readFileSync(path.join(__dirname, "..", "Sources", "AgentMood.swift"), "utf8");
  for (const label of ["小人心情说明", "活力", "满血", "忙碌", "犯困", "喝咖啡", "精疲力竭", "幽灵", "Energetic", "Recharged", "Busy", "Sleepy", "Coffee", "Exhausted", "Ghost"]) {
    assert.match(moodSource, new RegExp(label));
  }
});

test("draws wide hatless/footless avatars with large faces and oversized side props", () => {
  const avatarSource = fs.readFileSync(path.join(__dirname, "..", "Sources", "AvatarView.swift"), "utf8");
  assert.match(avatarSource, /static let gridWidth = 23/);
  assert.match(avatarSource, /static let gridHeight = 14/);
  assert.doesNotMatch(avatarSource, /var hat:/);
  assert.match(avatarSource, /final class AgentSpritePreviewView: NSView/);
  assert.match(avatarSource, /init\(state: AgentMoodState, kind: AgentKind = \.outline/);
  assert.match(avatarSource, /if kind == \.outline/);
  assert.match(source, /avatarContentWidth\(barHeight: height, scale: scale, showFaces: showFaces\) \+ avatarPadding \* 2/);
  assert.match(source, /makeMoodLegendView\(\)/);
  assert.match(source, /AgentSpritePreviewView\(state: entry\.state/);
});

test("auto-shrinks when macOS hides or clips an overflowing status item and restores on screen change", () => {
  assert.match(source, /enum MenuBarFitPlanner/);
  assert.match(source, /private func hasWideExternalDisplay\(\) -> Bool/);
  assert.match(source, /CGDisplayIsBuiltin/);
  assert.match(source, /let effectiveStep = hasWideExternalDisplay\(\) \? 0 : autoFitShrinkStep/);
  assert.match(source, /private func isStatusItemClipped\(\) -> Bool/);
  assert.match(source, /window\.occlusionState\.contains\(\.visible\)/);
  assert.match(source, /screen\.auxiliaryTopRightArea/);
  assert.match(source, /private func hasVisibleMenuBar\(\) -> Bool/);
  assert.match(source, /NSApplication\.didChangeScreenParametersNotification/);
  assert.match(source, /NSWindow\.didChangeOcclusionStateNotification/);
  assert.match(source, /clearSavedStatusItemPositions\(\)/);
  assert.match(source, /private func restoreAutoFitIfRoom\(\)/);
});

test("avatar slot: optional face, one 5h wave bar, full-height mood prop, one weekly wave bar, agent border", () => {
  const avatarSource = fs.readFileSync(path.join(__dirname, "..", "Sources", "AvatarView.swift"), "utf8");
  assert.match(source, /UserDefaults\.standard\.object\(forKey: "showFaces"\) as\? Bool \?\? false/);
  assert.match(source, /title: showFaces \? "Hide Faces" : "Show Faces"/);
  assert.doesNotMatch(source, /layout\.timeBar/);
  assert.match(source, /drawWaveBar\(layout\.usageBar, vertical: true, used: provider\.topPct, time: provider\.windowTimePct/);
  assert.match(source, /drawWaveBar\(layout\.weeklyBar, vertical: true, used: provider\.bottomPct, time: provider\.weekTimePct/);
  assert.match(source, /let weeklyBar = NSRect\(x: area\.maxX - Self\.sideBarWidth/);
  assert.match(source, /paceColor\(PaceBar\.level\(used:/);
  assert.match(source, /PaceBar\.thickness\(activity, at: f\)/);
  assert.doesNotMatch(source, /TimeMarkerStyle/);
  assert.match(source, /fill\(x: rect\.minX - o, y: y, w: rect\.width \+ o \* 2, h: w\)/);
  assert.match(source, /fill\(x: x, y: rect\.minY - o, w: w, h: rect\.height \+ o \* 2\)/);
  assert.match(source, /static let timeTickOverhang: CGFloat = 1/);
  assert.match(source, /static let sideBarWidth: CGFloat = 4/);
  assert.match(source, /\} else if avatar != nil \{\n\s+drawAvatarBorder\(in: bgRect, theme: provider\.theme\)/);
  assert.match(avatarSource, /static func propBounds\(_ grid: \[\[Character\]\]\)/);
  assert.match(avatarSource, /let p = min\(propRect\.height \/ rows, propRect\.width \/ cols\)/);
  assert.match(source, /static func propInnerHeight\(barHeight: CGFloat\) -> CGFloat \{\n\s+max\(8, barHeight - avatarBorderWidth \* 2\)/);
  assert.match(source, /return \(sideBarWidth \+ sideBarGap\) \* 2 \+ face \+ faceGap \+ propSlotWidth\(barHeight: barHeight, scale: scale\)/);
  assert.doesNotMatch(source, /weeklyBarHeight/);
  assert.match(source, /static let avatarBorderWidth: CGFloat = 2/);
});

console.log(`\n${passed + failed} tests: ${passed} passed, ${failed} failed\n`);
process.exit(failed ? 1 : 0);
