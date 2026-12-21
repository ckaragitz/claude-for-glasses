import {ScrollView, TextColor, TextStyle, TextView} from '@wearables-ui-toolkit/mrbd';
import {Clawd} from './Brand';

/** Empty state for the Agents route: Clawd napping until there is a job. */
export function NoAgents() {
  return (
    <ScrollView insetForHeader ariaLabel="No agents yet">
      <div className="content-inset hello">
        <Clawd mood="sleepy" size="large" />
        <TextView as="p" textStyle={TextStyle.BODY2} textColor={TextColor.SECONDARY}>
          No agents yet. Start one and it keeps working in the cloud while you go about your day.
        </TextView>
      </div>
    </ScrollView>
  );
}
