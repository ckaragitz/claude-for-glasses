import type React from 'react';
import starburstUrl from '../assets/brand/claude-starburst.svg';
import clawdUrl from '../assets/brand/clawd.svg';
import type {Phase} from '../relay';

/**
 * Claude's real marks, used as shipped (src/assets/brand), never redrawn.
 *
 * Starburst = Claude at work: thinking, searching, writing. It turns a little
 * with every streamed fragment (event-driven, so it moves exactly as fast as
 * Claude produces output) and breathes while Claude is busy.
 *
 * Clawd = Claude's personality: greeting, agents doing a job, asking you for
 * permission, celebrating a finished task.
 */

export function Starburst({phase, pulse, size = 'medium'}: {phase: Phase; pulse: number; size?: 'medium' | 'large'}) {
  const active = phase === 'thinking' || phase === 'searching' || phase === 'working' || phase === 'writing';
  return (
    <span
      className={`starburst starburst-${size} ${active ? 'starburst-active' : ''} starburst-${phase}`}
      style={{'--burst-turn': `${(pulse * 11) % 360}deg`} as React.CSSProperties}
      role="img"
      aria-label={`Claude is ${phase}`}>
      <img src={starburstUrl} alt="" />
    </span>
  );
}

export type ClawdMood = 'idle' | 'working' | 'asking' | 'happy' | 'sleepy';

export function Clawd({mood = 'idle', size = 'medium'}: {mood?: ClawdMood; size?: 'medium' | 'large'}) {
  return (
    <span className={`clawd clawd-${size} clawd-${mood}`} role="img" aria-label="Clawd">
      <img src={clawdUrl} alt="" />
    </span>
  );
}
