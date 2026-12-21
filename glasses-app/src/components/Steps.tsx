import {TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import checkFilled from '@wearables-ui-toolkit/icons/svg/circlecheck__filled.svg';
import xFilled from '@wearables-ui-toolkit/icons/svg/circlex__filled.svg';
import documentFilled from '@wearables-ui-toolkit/icons/svg/document__filled.svg';
import codeFilled from '@wearables-ui-toolkit/icons/svg/documentformatcode__filled.svg';
import globeFilled from '@wearables-ui-toolkit/icons/svg/globe__filled.svg';
import pencilFilled from '@wearables-ui-toolkit/icons/svg/pencil__filled.svg';
import searchFilled from '@wearables-ui-toolkit/icons/svg/circlesearch__filled.svg';
import sparkleFilled from '@wearables-ui-toolkit/icons/svg/starfourpoint__filled.svg';
import boltFilled from '@wearables-ui-toolkit/icons/svg/bolt__filled.svg';
import type {Step} from '../feed';
import type {StepIcon} from '../relay';

const ICONS: Record<StepIcon, string> = {
  search: searchFilled,
  globe: globeFilled,
  terminal: boltFilled,
  file: documentFilled,
  pencil: pencilFilled,
  code: codeFilled,
  sparkle: sparkleFilled,
  check: checkFilled,
};

/**
 * Claude's tool steps as a compact, read-only timeline. Rows have no action,
 * so they are ordinary text rather than focus stops.
 */
export function Steps({steps, limit}: {steps: Step[]; limit?: number}) {
  if (steps.length === 0) return null;
  const shown = limit ? steps.slice(-limit) : steps;
  const hidden = steps.length - shown.length;
  return (
    <ol className="steps" aria-label="Steps">
      {hidden > 0 && (
        <li className="step">
          <span className="step-icon" aria-hidden="true" />
          <TextView as="span" textStyle={TextStyle.META1} textColor={TextColor.SECONDARY}>
            {`${hidden} earlier ${hidden === 1 ? 'step' : 'steps'}`}
          </TextView>
        </li>
      )}
      {shown.map(step => (
        <li key={step.id} className={`step step-${step.status}`}>
          <img
            className="step-icon uit-color-icon-secondary"
            src={step.status === 'done' ? checkFilled : step.status === 'failed' ? xFilled : ICONS[step.icon]}
            alt=""
          />
          <span className="step-copy">
            <TextView as="span" textStyle={TextStyle.META1_EMPHASIZED}>
              {step.label}
            </TextView>
            {step.detail && (
              <TextView
                as="span"
                textStyle={TextStyle.META2}
                textColor={TextColor.SECONDARY}
                className={step.icon === 'terminal' || step.icon === 'file' || step.icon === 'code' ? 'step-mono' : undefined}>
                {step.detail}
              </TextView>
            )}
          </span>
        </li>
      ))}
    </ol>
  );
}
