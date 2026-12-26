import React from 'react';
import ReactDOM from 'react-dom/client';
import { App } from './App';
import { UGEBrowserView } from './components/UGEBrowserView';
import './styles.css';

const params = new URLSearchParams(window.location.search);
const windowMode = params.get('window');
const initialURL = params.get('url') || undefined;

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    {windowMode === 'uge' ? <UGEBrowserView initialURL={initialURL} /> : <App />}
  </React.StrictMode>
);
