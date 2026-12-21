import {Button, ButtonRail, InputTextView, Page, Panel, ScrollView, TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import stopFilled from '@wearables-ui-toolkit/icons/svg/circlestop__filled.svg';
import alertFilled from '@wearables-ui-toolkit/icons/svg/circlealert__filled.svg';
import plusFilled from '@wearables-ui-toolkit/icons/svg/circleplus__filled.svg';
import {useEffect, useRef, useState} from 'react';
import {useNavigate, useParams} from 'react-router-dom';
import {Status} from '../components/StatusPanel';
import {Steps} from '../components/Steps';
import {isBusy} from '../feed';
import {relay} from '../relay';
import {useRunFeed, useStore} from '../store';

function headerStatus(phase: string, done: boolean, error?: string): string {
  if (error) return 'Failed';
  if (done) return 'Done';
  if (phase === 'waiting') return 'Needs OK';
  return 'Working';
}

export function RunPage() {
  const {id = ''} = useParams();
  const navigate = useNavigate();
  const {runs, refreshRuns} = useStore();
  const feed = useRunFeed(id);
  const [followUp, setFollowUp] = useState('');
  const shownApproval = useRef<string | undefined>(undefined);
  const run = runs.find(r => r.id === id);
  const busy = isBusy(feed);

  useEffect(() => {
    if (!run) refreshRuns().catch(() => undefined);
  }, [run, refreshRuns]);

  // When the agent asks permission, take the wearer straight to the decision.
  useEffect(() => {
    if (feed.approval && shownApproval.current !== feed.approval.id) {
      shownApproval.current = feed.approval.id;
      navigate(`/runs/${id}/approve`);
    }
  }, [feed.approval, id, navigate]);

  const action = feed.approval
    ? {title: 'Review step', icon: alertFilled, run: () => navigate(`/runs/${id}/approve`)}
    : busy
      ? {title: 'Stop agent', icon: stopFilled, run: () => void relay.interrupt(id).catch(() => undefined)}
      : {title: 'New task', icon: plusFilled, run: () => navigate('/agents/new')};

  return (
    <Page
      headerText="Agent"
      headerMetadata={headerStatus(feed.phase, feed.done, feed.error)}
      headerIsLoading={busy}
      enableSystemBarInset={false}>
      <div className="action-page-shell">
        <ScrollView insetForHeader ariaLabel="Agent progress" tabIndex={0}>
          <Panel width="100%">
            <div className="panel-inset">
              <Status mark="clawd" feed={feed} eyebrow="TASK" subject={run?.title ?? 'Agent task'} />
            </div>
          </Panel>
          <div className="content-inset">
            {feed.text && (
              <TextView as="p" textStyle={TextStyle.BODY2} className="answer-text">
                {feed.text.trim()}
              </TextView>
            )}
            <Steps steps={feed.steps} limit={feed.done ? 3 : 6} />
            {feed.note && (
              <TextView as="p" textStyle={TextStyle.META2} textColor={TextColor.SECONDARY}>
                {feed.note}
              </TextView>
            )}
            {feed.error && (
              <TextView as="p" textStyle={TextStyle.BODY2_EMPHASIZED}>
                {feed.error}
              </TextView>
            )}
            {feed.done && (
              <InputTextView
                text={followUp}
                hint="Follow up"
                actionLabel="Send"
                onTextChange={setFollowUp}
                onSend={text => {
                  setFollowUp('');
                  void relay.followUp(id, text).catch(() => undefined);
                }}
                inputProps={{'aria-label': 'Follow up with the agent', maxLength: 2000}}
              />
            )}
          </div>
        </ScrollView>
        <div className="action-dock">
          <ButtonRail>
            {/* One stable Button whose action follows the run, so focus never drops. */}
            <Button title={action.title} icon={action.icon} onClick={action.run} />
          </ButtonRail>
        </div>
      </div>
    </Page>
  );
}
