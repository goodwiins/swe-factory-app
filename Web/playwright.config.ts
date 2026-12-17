import { defineConfig } from '@playwright/test'

const baseURL = 'http://127.0.0.1:19683'
export default defineConfig({
  testDir: 'tests',
  use: { baseURL },
  projects: [
    { name: 'phone', use: { browserName: 'webkit', viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true } },
    { name: 'tablet', use: { browserName: 'webkit', viewport: { width: 820, height: 1080 }, isMobile: true, hasTouch: true } },
    { name: 'desktop', use: { browserName: 'chromium', viewport: { width: 1440, height: 900 } } },
  ],
  webServer: {
    command: '/usr/bin/python3 -ISB server.py --demo --port 19683', url: baseURL,
    reuseExistingServer: false,
    gracefulShutdown: { signal: 'SIGINT', timeout: 3000 },
  },
})
