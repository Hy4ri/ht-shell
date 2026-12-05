import { Contrast, Hct, lstarFromArgb, SchemeTonalSpot, argbFromHex, hexFromArgb } from '@material/material-color-utilities';

const [seed] = process.argv.slice(2);
if (!/^#[a-f0-9]{6}$/i.test(seed)) throw new Error('Expected an RGB hex seed');
const m = new SchemeTonalSpot(Hct.fromInt(argbFromHex(seed)), true, 0);
// Use the deepest primary tone that still reads as shell text and focus chrome.
let primary = m.primary;
for (let tone = 66; tone < 80; tone++) {
  const ratio = (bg) => Contrast.ratioOfTones(tone, lstarFromArgb(bg));
  if (ratio(m.surface) >= 4.55 && ratio(m.surfaceContainer) >= 4.55 &&
      ratio(m.surfaceContainerHighest) >= 3.05 && ratio(m.primaryContainer) >= 3.05) {
    primary = m.primaryPalette.tone(tone);
    break;
  }
}
const success = Hct.from(142, 42, 76).toInt();
const roles = {
  bg_deep: m.surfaceContainerLowest, bg: m.surface, surface: m.surfaceContainer,
  hover: m.surfaceContainerHigh, pressed: m.surfaceContainerHighest,
  fg: m.onSurface, fg_secondary: m.onSurfaceVariant, fg_muted: m.onSurfaceVariant,
  accent: primary, accent_bg: m.primaryContainer, on_accent: m.onPrimary,
  danger: m.errorContainer, success, warning: m.tertiary, error: m.error,
  info: m.secondary, border: m.outlineVariant, scrim: m.scrim,
};
for (const [role, argb] of Object.entries(roles)) {
  console.log(role, hexFromArgb(argb) + (role === 'scrim' ? '88' : ''));
}
