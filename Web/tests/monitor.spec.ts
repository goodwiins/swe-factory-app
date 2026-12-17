import { test, expect } from '@playwright/test'

test('monitor jobs, attention, PR checks and individual Macs', async ({ page }, info) => {
  const errors: string[] = []
  page.on('pageerror', error => errors.push(error.message))
  const click = (name: string) => page.getByRole('button', { name, exact: true }).click()
  const tickets = page.locator('.ticket')
  await page.goto('/')
  await expect(tickets).toHaveCount(8)
  await expect(page.getByText('Sample data')).toBeVisible()
  await expect(page.getByRole('button', { name: info.project.name === 'desktop' ? 'Board' : 'List', exact: true }))
    .toHaveAttribute('aria-pressed', 'true')
  await page.evaluate(() => document.fonts.ready)
  const noOverflow = () => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)
  expect(await noOverflow()).toBeTruthy()
  if (process.env.GALLERY && info.project.name !== 'tablet') {
    await page.screenshot({ path: '../docs/screenshots/web-' + info.project.name + '.png' })
  }
  await click('Board')
  await expect(page.locator('.board > section')).toHaveCount(4)
  expect(await noOverflow()).toBeTruthy()
  await click('List')
  await page.getByLabel('Search').fill('webhook')
  await expect(tickets).toHaveCount(1)
  await tickets.first().click()
  await expect(page.getByRole('dialog')).toContainText('Integration tests')
  await click('Close details')
  await click('Needs you')
  await expect(tickets).toHaveCount(2)
  await page.getByLabel('Filter by Mac').selectOption({ label: 'Mac mini' })
  await expect(tickets).toHaveCount(1)
  await click('Pull requests')
  await expect(tickets).toHaveCount(2)
  await click('Agents')
  await expect(page.locator('.worker')).toHaveCount(4)
  await click('Macs')
  await expect(page.locator('.machine')).toHaveCount(1)
  await page.getByLabel('Filter by Mac').selectOption('')
  await expect(page.locator('.machine')).toHaveCount(2)
  await expect(page.getByText('63% free memory')).toBeVisible()
  await expect(page.getByText('42% free memory')).toBeVisible()
  if (process.env.GALLERY && info.project.name === 'tablet') {
    await page.screenshot({ path: '../docs/screenshots/web-tablet.png' })
  }
  await page.getByLabel('Search').fill('unknown')
  await expect(page.getByText('No matches')).toBeVisible()
  await click('Clear filters')
  await expect(page.locator('.machine')).toHaveCount(2)
  expect(errors).toEqual([])
})

test('loss of the feed retires live rows, reconnect restores them', async ({ page }) => {
  await page.goto('/')
  await expect(page.locator('.ticket')).toHaveCount(8)
  await page.evaluate(() => window.dispatchEvent(new Event('offline')))
  await expect(page.getByRole('status')).toContainText('Connection lost')
  await expect(page.locator('.ticket').getByText('Cached')).toHaveCount(8)
  await page.evaluate(() => window.dispatchEvent(new Event('online')))
  await expect(page.locator('.connection')).toHaveText('Live')
  await expect(page.locator('.ticket').getByText('Cached')).toHaveCount(0)
})

test('manifest, install icons and offline shell without stored job data', async ({ page, context }) => {
  await page.goto('/')
  await expect(page.locator('.ticket')).toHaveCount(8)
  const manifest = await page.request.get('/app.webmanifest')
  const { display, icons } = await manifest.json()
  expect(display).toBe('standalone')
  for (const icon of icons) {
    const response = await page.request.get(icon.src)
    expect(response.headers()['content-type']).toBe('image/png')
  }
  await page.evaluate(async () => { await navigator.serviceWorker.ready })
  expect(await page.evaluate(() => caches.keys())).toEqual([])
  await page.reload()
  await expect(page.locator('.ticket')).toHaveCount(8)
  await context.setOffline(true)
  await page.reload()
  await expect(page.getByText('SWE Factory is offline')).toBeVisible()
  await expect(page.locator('.ticket')).toHaveCount(0)
})

test('locked screen keeps the event stream closed until the host accepts the key', async ({ page }) => {
  let allowed = false
  let streams = 0
  page.on('request', request => { if (request.url().endsWith('/api/events')) streams++ })
  await page.route('**/api/session', async route => {
    if (route.request().method() === 'GET') return route.fulfill({ json: { allowed } })
    allowed = route.request().postData() === 'sample-only'
    return route.fulfill({ status: allowed ? 204 : 401 })
  })
  await page.goto('/')
  await page.getByLabel('Access key').fill('wrong')
  await page.getByRole('button', { name: 'Connect' }).click()
  await expect(page.getByRole('alert')).toBeVisible()
  expect(streams).toBe(0)
  await page.getByLabel('Access key').fill('sample-only')
  await page.getByRole('button', { name: 'Connect' }).click()
  await expect(page.locator('.ticket')).toHaveCount(8)
  expect(streams).toBe(1)
  expect(page.url()).not.toContain('sample-only')
})
