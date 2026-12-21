import {App} from '@wearables-ui-toolkit/mrbd';
import {ReactRouterNavigationProvider, ReactRouterPageTransition} from '@wearables-ui-toolkit/mrbd/react-router';
import {BrowserRouter, Navigate, Route, Routes} from 'react-router-dom';
import {StoreProvider} from './store';
import {AgentsPage} from './screens/AgentsPage';
import {ApprovalPage} from './screens/ApprovalPage';
import {AskPage} from './screens/AskPage';
import {NewTaskPage} from './screens/NewTaskPage';
import {RunPage} from './screens/RunPage';

export default function Root() {
  return (
    <BrowserRouter>
      <ReactRouterNavigationProvider fallbackTo="/">
        <App>
          <StoreProvider>
            <ReactRouterPageTransition>
              {({location}) => (
                <Routes location={location}>
                  <Route path="/" element={<AskPage />} />
                  <Route path="/agents" element={<AgentsPage />} />
                  <Route path="/agents/new" element={<NewTaskPage />} />
                  <Route path="/runs/:id" element={<RunPage />} />
                  <Route path="/runs/:id/approve" element={<ApprovalPage />} />
                  <Route path="*" element={<Navigate to="/" replace />} />
                </Routes>
              )}
            </ReactRouterPageTransition>
          </StoreProvider>
        </App>
      </ReactRouterNavigationProvider>
    </BrowserRouter>
  );
}
