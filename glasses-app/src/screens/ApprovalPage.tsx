import {Button, ButtonRail, Page, Panel, ScrollView, TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import checkFilled from '@wearables-ui-toolkit/icons/svg/circlecheck__filled.svg';
import xFilled from '@wearables-ui-toolkit/icons/svg/circlex__filled.svg';
import {useState} from 'react';
import {useNavigate, useParams} from 'react-router-dom';
import {Clawd} from '../components/Brand';
import {CodeBlock} from '../components/RichText';
import {relay} from '../relay';
import {useRunFeed} from '../store';

/**
 * A blocking decision gets its own route: the agent paused before a risky
 * step (for example a shell command) and waits for the wearer. System Back
 * leaves without deciding; the relay denies automatically after a timeout.
 */
export function ApprovalPage() {
  const {id = ''} = useParams();
  const navigate = useNavigate();
  const feed = useRunFeed(id);
  const [sending, setSending] = useState<'allow' | 'deny'>();
  const approval = feed.approval;

  const decide = (allow: boolean) => {
    if (!approval || sending) return;
    setSending(allow ? 'allow' : 'deny');
    relay
      .decide(id, approval.id, allow)
      .catch(() => undefined)
      .finally(() => navigate(-1));
  };

  return (
    <Page headerText="Allow step?" enableSystemBarInset={false}>
      <div className="action-page-shell">
        <ScrollView insetForHeader ariaLabel="Agent approval request" tabIndex={0}>
            <Panel width="100%">
              <div className="panel-inset">
                <div className="approval-mark">
                  <Clawd mood="asking" />
                </div>
                {approval ? (
                  <>
                    <TextView as="p" textStyle={TextStyle.LABEL} textColor={TextColor.SECONDARY}>
                      THE AGENT WANTS TO
                    </TextView>
                    <TextView as="p" textStyle={TextStyle.BODY2_EMPHASIZED}>
                      {approval.action ?? approval.summary}
                    </TextView>
                    {approval.code && <CodeBlock code={approval.code} lang={approval.tool === 'bash' ? 'shell' : undefined} />}
                    <TextView as="p" textStyle={TextStyle.META1} textColor={TextColor.SECONDARY}>
                      Nothing runs until you choose. No answer means no.
                    </TextView>
                  </>
                ) : (
                  <TextView as="p" textStyle={TextStyle.BODY2} textColor={TextColor.SECONDARY}>
                    {feed.phaseLabel === 'Connecting' ? 'Loading request…' : 'Nothing is waiting for approval.'}
                  </TextView>
                )}
              </div>
            </Panel>
        </ScrollView>
        <div className="action-dock">
          <ButtonRail>
            <Button title="Allow" icon={checkFilled} showLoader={sending === 'allow'} disabled={!approval} onClick={() => decide(true)} />
            <Button title="Deny" icon={xFilled} showLoader={sending === 'deny'} disabled={!approval} onClick={() => decide(false)} />
          </ButtonRail>
        </div>
      </div>
    </Page>
  );
}
