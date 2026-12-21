import {TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import type {Feed} from '../feed';
import {Clawd, Starburst, type ClawdMood} from './Brand';

type StatusProps = {feed: Feed; eyebrow: string; subject: string; mark?: 'starburst' | 'clawd'};

function moodFor(feed: Feed): ClawdMood {
  if (feed.phase === 'waiting') return 'asking';
  if (feed.phase === 'done') return feed.error ? 'sleepy' : 'happy';
  if (feed.phase === 'error') return 'sleepy';
  return 'working';
}

/**
 * What Claude is doing right now, beside the question or task. Chat uses the
 * starburst; agents use Clawd, who is the one out doing the job.
 */
export function Status({feed, eyebrow, subject, mark = 'starburst'}: StatusProps) {
  return (
    <div className="status-panel">
      <div className="status-mark">
        {mark === 'clawd' ? <Clawd mood={moodFor(feed)} /> : <Starburst phase={feed.phase} pulse={feed.pulse} />}
      </div>
      <div className="status-copy">
        <TextView as="p" textStyle={TextStyle.LABEL} textColor={TextColor.SECONDARY}>
          {eyebrow}
        </TextView>
        <TextView as="p" textStyle={TextStyle.BODY2_EMPHASIZED}>
          {subject}
        </TextView>
        <TextView as="p" textStyle={TextStyle.META1} className="status-line" aria-live="polite">
          {feed.phaseLabel}
        </TextView>
      </div>
    </div>
  );
}
