import SpikeKit
import SwiftUI

/// Beta 51: how long a key is held for its symbols, and the space bar for the cursor (`HoldTime`), with a line to try it on:
/// the keyboard reads the time at each key, so one that's open over this page follows the slider.
struct HoldTimeSection: View {
    @Binding var milliseconds: Int
    @State private var trial = ""
    /// Counts the round buttons' steps, for their tick.
    @State private var nudges = 0

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                // One line; at a large text size Default goes under it, and at the largest everything is under one another.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.md) { name; Spacer(minLength: Theme.Space.sm); value; back }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Theme.Space.md) { name; Spacer(minLength: Theme.Space.sm); value }
                        back
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xs) { name; value; back }
                }
                HStack(spacing: Theme.Space.md) {
                    nudge("minus", by: -HoldTime.step, spoken: "\(HoldTime.step) milliseconds shorter")
                        .disabled(milliseconds <= HoldTime.shortest)
                    // (No `step:`: iOS draws a tick for each, and these would be 180. The value snaps to them instead.)
                    Slider(value: Binding { Double(milliseconds) } set: { if HoldTime.snapped($0) != milliseconds { milliseconds = HoldTime.snapped($0) } },
                           in: Double(HoldTime.shortest)...Double(HoldTime.longest))
                        .accessibilityLabel("Hold time")
                        .accessibilityValue("\(milliseconds) milliseconds")
                        .sensoryFeedback(.selection, trigger: milliseconds / 50)
                    nudge("plus", by: HoldTime.step, spoken: "\(HoldTime.step) milliseconds longer")
                        .disabled(milliseconds >= HoldTime.longest)
                }
                .sensoryFeedback(.selection, trigger: nudges)
            }
            .padding(.vertical, Theme.Space.xs)
            TextField("Try it", text: $trial, prompt: Theme.hint("Try it here: hold e, or the space bar"))
                .accessibilityLabel("Try the hold time")
        } header: {
            Heading("Hold a key")
        } footer: {
            Text("How long you hold a letter for its symbols, return for the emoji, or the space bar to move the cursor. Under 150 ms, a slow tap can count as a hold.")
                .note()
        }
    }

    private var name: some View { Text("Hold time") }

    private var value: some View {
        Text("\(milliseconds) ms").font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
    }

    private var back: some View {
        Button("Default") { milliseconds = HoldTime.standard }
            .pillButton(prominent: false)
            .disabled(milliseconds == HoldTime.standard)
            .accessibilityLabel("Back to \(HoldTime.standard) milliseconds")
    }

    /// One step, or one after another while it's held.
    private func nudge(_ symbol: String, by step: Int, spoken: String) -> some View {
        Button {
            milliseconds = HoldTime.snapped(Double(milliseconds + step))
            nudges += 1
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: Theme.chip, height: Theme.chip)
                .choiceSurface(isOn: false)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(spoken)
    }
}
