import {
  Button,
  ButtonRail,
  InputTextView,
  Page,
  QuickReplyButton,
  ScrollView,
  TextColor,
  TextStyle,
  TextView,
} from '@wearables-ui-toolkit/mrbd';
import robotFilled from '@wearables-ui-toolkit/icons/svg/robot__filled.svg';
import newChatFilled from '@wearables-ui-toolkit/icons/svg/speechbubbleplus__filled.svg';
import {useState} from 'react';
import {useNavigate} from 'react-router-dom';
import {Clawd} from '../components/Brand';
import {Status} from '../components/StatusPanel';
import {Steps} from '../components/Steps';
import {isBusy} from '../feed';
import {useStore} from '../store';

const SUGGESTIONS = ['Weather today', "What's in the news?", 'Tell me a fun fact'];

/** Show only the latest part of Claude's thinking summary: a glance, not a transcript. */
function thinkingTail(text: string): string {
  const t = text.trim();
  return t.length > 140 ? `…${t.slice(-139).replace(/^\S*\s/, '')}` : t;
}

export function AskPage() {
  const {chat, prompt, ask, newChat, health, healthError} = useStore();
  const [draft, setDraft] = useState('');
  const navigate = useNavigate();
  const busy = isBusy(chat);
  const answering = chat.text.length > 0;

  const send = (text: string) => {
    ask(text);
    setDraft('');
  };

  const input = (
    <InputTextView
      text={draft}
      hint={prompt ? 'Ask a follow-up' : 'Ask Claude anything'}
      actionLabel="Ask"
      onTextChange={setDraft}
      onSend={send}
      showLoader={busy}
      loadingLabel="Claude is working"
      inputProps={{'aria-label': 'Ask Claude', maxLength: 2000}}
    />
  );

  return (
    <Page
      headerText="Claude"
      headerMetadata={healthError ? 'Offline' : health?.mode === 'mock' ? 'Demo' : undefined}
      headerIsLoading={busy}
      enableSystemBarInset={false}>
      <div className="action-page-shell">
        <ScrollView insetForHeader ariaLabel="Conversation with Claude" tabIndex={0}>
          <div className="content-inset">
            {prompt ? (
              <>
                <Status feed={chat} eyebrow="YOU ASKED" subject={prompt} />
                {answering ? (
                  <TextView as="p" textStyle={TextStyle.BODY2} className="answer-text">
                    {chat.text}
                  </TextView>
                ) : (
                  chat.thinking && (
                    <TextView as="p" textStyle={TextStyle.META1} textColor={TextColor.SECONDARY} className="thinking-text">
                      {thinkingTail(chat.thinking)}
                    </TextView>
                  )
                )}
                {chat.sources.length > 0 && (
                  <TextView as="p" textStyle={TextStyle.META2} textColor={TextColor.SECONDARY}>
                    {`Sources: ${chat.sources.map(s => s.domain).join(', ')}`}
                  </TextView>
                )}
                {chat.note && (
                  <TextView as="p" textStyle={TextStyle.META2} textColor={TextColor.SECONDARY}>
                    {chat.note}
                  </TextView>
                )}
                {chat.error && (
                  <TextView as="p" textStyle={TextStyle.BODY2_EMPHASIZED}>
                    {chat.error}
                  </TextView>
                )}
                <Steps steps={chat.steps} limit={answering ? 2 : 3} />
                {!busy && input}
              </>
            ) : (
              <>
                <div className="hello">
                  <Clawd mood={healthError ? 'sleepy' : 'idle'} size="large" />
                  <TextView as="p" textStyle={TextStyle.BODY2} textColor={TextColor.SECONDARY}>
                    {healthError ? 'Cannot reach Claude. Check the phone connection.' : 'Hi! Pinch the field and just talk.'}
                  </TextView>
                </div>
                {input}
                {!healthError && (
                  <div className="suggestions">
                    {SUGGESTIONS.map(s => (
                      <QuickReplyButton key={s} title={s} onClick={() => send(s)} />
                    ))}
                  </div>
                )}
              </>
            )}
          </div>
        </ScrollView>
        <div className="action-dock">
          <ButtonRail>
            <Button title="Agents" icon={robotFilled} onClick={() => navigate('/agents')} />
            <Button title="New chat" icon={newChatFilled} onClick={newChat} disabled={!prompt} />
          </ButtonRail>
        </div>
      </div>
    </Page>
  );
}
