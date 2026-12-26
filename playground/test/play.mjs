// 起本地服务器 + 用本机 Chrome 打开试玩版，测试脚本共用。
import { chromium } from 'playwright-core'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { createServer } from 'vite'

export const APP = path.dirname(path.dirname(fileURLToPath(import.meta.url)))

/** 用完一定关掉浏览器和服务器。 */
export async function withPage(query, fn, { width = 1472, height = 820 } = {}) {
  const server = await createServer({ root: APP, logLevel: 'error', server: { port: +(process.env.PLAY_PORT ?? 18811), host: '127.0.0.1' } })
  await server.listen()
  const url = `http://127.0.0.1:${server.config.server.port ?? 8791}`
  const real = server.resolvedUrls?.local?.[0]?.replace(/\/$/, '') ?? url
  let browser
  try {
    browser = await chromium.launch({ channel: 'chrome', headless: true, args: ['--use-angle=d3d11', '--enable-gpu', '--ignore-gpu-blocklist'] })
    const page = await browser.newPage({ viewport: { width, height }, hasTouch: true })
    const errors = []
    page.on('pageerror', e => errors.push(e.message))
    page.on('console', m => { if (m.type() === 'error' || m.type() === 'warning') errors.push(m.text()) })
    await page.goto(`${real}/?${query}`)
    await page.waitForFunction(() => window.app?.ready, null, { timeout: 60000 }).catch(() => { throw new Error(`一分钟没打开 ${query}：${errors.slice(0, 5).join(' | ')}`) })
    return await fn(page, errors)
  } finally {
    await browser?.close()
    await server.close()
  }
}
