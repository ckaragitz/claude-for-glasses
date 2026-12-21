import {ButtonRail, InputTextView, Page, QuickReplyButton, ScrollView, TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import {useState} from 'react';
import {useNavigate} from 'react-router-dom';
import {useStore} from '../store';

const EXAMPLES = [
  'Research the best robot vacuum under $400',
  'Plan a 3-day trip to Chicago',
  'Summarize this week in AI news',
];

export function NewTaskPage() {
  const {startRun} = useStore();
  const navigate = useNavigate();
  const [draft, setDraft] = useState('');
  const [starting, setStarting] = useState(false);
  const [error, setError] = useState<string>();

  const start = (task: string) => {
    if (starting) return;
    setStarting(true);
    setError(undefined);
    startRun(task)
      .then(run => navigate(`/runs/${run.id}`, {replace: true}))
      .catch((err: unknown) => {
        setStarting(false);
        setError(err instanceof Error ? err.message : 'Could not start the agent');
      });
  };

  return (
    <Page headerText="New task" enableSystemBarInset={false}>
      <div className="action-page-shell">
        <ScrollView insetForHeader ariaLabel="Describe the agent task">
          <div className="content-inset">
            <InputTextView
              text={draft}
              hint="Describe a task"
              actionLabel="Start agent"
              onTextChange={setDraft}
              onSend={start}
              showLoader={starting}
              loadingLabel="Starting agent"
              inputProps={{'aria-label': 'Agent task', maxLength: 2000}}
            />
            <TextView as="p" textStyle={TextStyle.META1} textColor={TextColor.SECONDARY}>
              {error ?? 'A Claude agent works on it in the cloud. Check back anytime.'}
            </TextView>
          </div>
        </ScrollView>
        <div className="action-dock">
          <ButtonRail>
            {EXAMPLES.map(task => (
              <QuickReplyButton key={task} title={task} onClick={() => start(task)} />
            ))}
          </ButtonRail>
        </div>
      </div>
    </Page>
  );
}
