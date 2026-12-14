// Use the package behind the selected CLI, including nvm and versioned .runtime links.
// CLI output (even jlist) can include banners and client/daemon version warnings.
'use strict';
const {realpathSync} = require('node:fs');
const path = require('node:path');
const {promisify} = require('node:util');

const supported = version => typeof version === 'string' && /^[67]\.\d+\.\d+$/.test(version);

async function main() {
    const root = path.resolve(path.dirname(realpathSync(process.argv[2])), '..');
    const pkg = require(path.join(root, 'package.json'));
    if (pkg.name !== 'pm2' || !supported(pkg.version)) {
        console.error('需要 npm 安装的 PM2 6.x 或 7.x。');
        process.exitCode = 1;
        return;
    }
    if (process.argv[3] === '--version') {
        console.log(pkg.version);
        return;
    }

    const pm2 = require(root);
    await promisify(pm2.connect).call(pm2);
    try {
        const daemon = await promisify(pm2.getVersion).call(pm2);
        if (!supported(daemon)) {
            console.error('无法确认 PM2 守护进程为受支持的 6.x 或 7.x，请核对 PM2_HOME。');
            process.exitCode = 1;
            return;
        }
        if (daemon !== pkg.version) {
            console.error(`PM2 客户端 ${pkg.version} 与守护进程 ${daemon} 版本不同，沿用现有守护进程。`);
        }
        const rows = await promisify(pm2.list).call(pm2);
        // Never forward environment variables or credentials from the process list.
        const result = rows.map(({name, pid, pm2_env: {pm_cwd, pm_exec_path, status}}) =>
            ({name, pid, pm2_env: {pm_cwd, pm_exec_path, status}}));
        process.stdout.write(JSON.stringify(result));
    } finally {
        pm2.disconnect();
    }
}

main().catch(() => {
    console.error('读取 PM2 进程列表失败，请检查所选 PM2 安装、部署账号及 PM2_HOME。');
    process.exitCode = 1;
});
