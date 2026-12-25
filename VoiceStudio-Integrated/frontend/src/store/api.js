import axios from 'axios';

export const API_BASE_URL = 'http://localhost:8000';

// The key is typed in Settings and kept in this browser. It is never built into the app.
const KEY_NAME = 'voicestudio_api_key';
export const getApiKey = () => localStorage.getItem(KEY_NAME) || '';
export const saveApiKey = (key) => localStorage.setItem(KEY_NAME, key.trim());

export const api = axios.create({ baseURL: API_BASE_URL });

api.interceptors.request.use((config) => {
  const key = getApiKey();
  if (key) config.headers['X-API-Key'] = key;
  return config;
});

// Turn refusals into messages a person can act on
api.interceptors.response.use(undefined, (error) => {
  if (error.response?.status === 401) {
    error.message = 'Missing or wrong API key. Add your API key in Settings.';
  } else if (typeof error.response?.data?.detail === 'string') {
    error.message = error.response.data.detail;
  }
  return Promise.reject(error);
});
