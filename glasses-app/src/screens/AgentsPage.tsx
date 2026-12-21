import {Button, ButtonRail, ListItem, Page, VerticalList} from '@wearables-ui-toolkit/mrbd';
import plusFilled from '@wearables-ui-toolkit/icons/svg/circleplus__filled.svg';
import robotFilled from '@wearables-ui-toolkit/icons/svg/robot__filled.svg';
import checkFilled from '@wearables-ui-toolkit/icons/svg/circlecheck__filled.svg';
import alertFilled from '@wearables-ui-toolkit/icons/svg/circlealert__filled.svg';
import {useEffect, useState} from 'react';
import {useNavigate} from 'react-router-dom';
import {NoAgents} from '../components/NoAgents';
import type {RunSummary} from '../relay';
import {usePageVisible, useStore} from '../store';

export function relativeTime(ts: number, now: number): string {
  const s = Math.max(0, Math.round((now - ts) / 1000));
  if (s < 45) return 'now';
  const m = Math.round(s / 60);
  if (m < 60) return `${m}m`;
  const h = Math.round(m / 60);
  if (h < 24) return `${h}h`;
  return `${Math.round(h / 24)}d`;
}

function iconFor(run: RunSummary) {
  if (run.status === 'idle') return checkFilled;
  if (run.status === 'failed' || run.status === 'waiting') return alertFilled;
  return robotFilled;
}

export function AgentsPage() {
  const {runs, refreshRuns} = useStore();
  const navigate = useNavigate();
  const visible = usePageVisible();
  const [now, setNow] = useState(() => Date.now());
  const active = runs.filter(r => r.status === 'running' || r.status === 'starting' || r.status === 'waiting').length;

  // Poll while this screen is visible; stop when hidden.
  useEffect(() => {
    if (!visible) return;
    const tick = () => {
      setNow(Date.now());
      refreshRuns().catch(() => undefined);
    };
    tick();
    const timer = setInterval(tick, 4000);
    return () => clearInterval(timer);
  }, [visible, refreshRuns]);

  return (
    <Page headerText="Agents" headerMetadata={active ? `${active} active` : undefined} enableSystemBarInset={false}>
      <div className="action-page-shell">
      {runs.length === 0 ? (
        <NoAgents />
      ) : (
      <VerticalList insetForHeader ariaLabel="Agent runs">
        {runs.map(run => (
          <ListItem
            key={run.id}
            title={run.title}
            subtitle={run.lastLine}
            timestamp={relativeTime(run.updatedAt, now)}
            icon={iconFor(run)}
            onClick={() => navigate(`/runs/${run.id}`)}
          />
        ))}
      </VerticalList>
      )}
        <div className="action-dock">
          <ButtonRail>
            <Button title="New task" icon={plusFilled} onClick={() => navigate('/agents/new')} />
          </ButtonRail>
        </div>
      </div>
    </Page>
  );
}
