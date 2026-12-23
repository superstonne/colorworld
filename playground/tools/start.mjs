// start.cmd 调用：第一次自动装依赖、转模型，然后起服务器并打开浏览器。
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const APP = path.dirname(path.dirname(fileURLToPath(import.meta.url)))
process.chdir(APP)
const run = (cmd, args, shell = false) => { if (spawnSync(cmd, args, { stdio: 'inherit', shell }).status) { console.log('没有成功，看上面的提示。'); process.exit(1) } }
if (!fs.existsSync('node_modules/vite')) { console.log('第一次使用，正在安装依赖，要几分钟…'); run('npm install', [], true) }
if (!fs.existsSync('public/worlds/index.json')) { console.log('第一次使用，正在转换模型…'); run(process.execPath, ['tools/convert.mjs']) }
const { createServer } = await import('vite')
const server = await createServer({ root: APP, logLevel: 'warn', server: { open: process.env.BROWSER !== 'none' } })
await server.listen()
console.log(`\n试玩版已打开：${server.resolvedUrls.local[0]}\n关掉这个窗口就停止。`)
