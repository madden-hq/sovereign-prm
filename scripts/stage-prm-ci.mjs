#!/usr/bin/env node
// Stage reviewed PRM inputs only; this script never starts Supabase.
import { lstat, mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

async function requireDirectory(path) {
    const stat = await lstat(path);
    if (!stat.isDirectory() || stat.isSymbolicLink()) {
        throw new Error(`Expected a directory without symlinks: ${path}`);
    }
}

async function sqlInputs(path) {
    await requireDirectory(path);
    const files = [];
    for (const name of (await readdir(path)).sort()) {
        const source = join(path, name);
        const stat = await lstat(source);
        if (stat.isSymbolicLink()) {
            throw new Error(`Symlinks are forbidden: ${source}`);
        }
        if (name.endsWith('.sql')) {
            if (!stat.isFile()) throw new Error(`Expected SQL file: ${source}`);
            files.push([name, await readFile(source)]);
        }
    }
    return files;
}

async function main() {
    // Check before any filesystem access, including creation of the target.
    if (process.env.CI !== 'true' || process.env.GITHUB_ACTIONS !== 'true') {
        throw new Error('Requires CI=true and GITHUB_ACTIONS=true');
    }
    const repo = fileURLToPath(new URL('../', import.meta.url));
    const source = join(repo, 'supabase');
    const target = join(repo, '.supabase-prm-tests');
    await requireDirectory(source);
    try {
        await lstat(target);
        throw new Error(`Refusing preexisting staging target: ${target}`);
    } catch (error) {
        if (error.code !== 'ENOENT') throw error;
    }
    const configPath = join(source, 'config.e2e.toml');
    const configStat = await lstat(configPath);
    if (!configStat.isFile() || configStat.isSymbolicLink()) {
        throw new Error('Expected a regular config.e2e.toml without symlinks');
    }
    const migrations = await sqlInputs(join(source, 'prm-migrations'));
    const tests = await sqlInputs(join(source, 'prm-tests'));
    if (!migrations.length) throw new Error('No reviewed PRM migrations found');
    const original = await readFile(configPath, 'utf8');
    let section = '';
    let sawProject = false;
    let sawSchemas = false;
    const lines = [];
    for (let line of original.split(/\r?\n/)) {
        const header = line.match(/^\s*\[([^\]]+)\]/);
        if (header) section = header[1];
        // Do not inherit Edge Function definitions or external template/key files.
        if (section.startsWith('functions.') || section.startsWith('auth.email.template.') ||
            section === 'db.seed' || section === 'db.migrations') continue;
        if (/^\s*signing_keys_path\s*=/.test(line)) continue;
        if (section === '' && /^\s*project_id\s*=/.test(line)) {
            line = 'project_id = "sovereign-prm-ci"';
            sawProject = true;
        }
        if (section === 'api' && /^\s*schemas\s*=/.test(line)) {
            const match = line.match(/^\s*schemas\s*=\s*(\[[^\]]*\])\s*(?:#.*)?$/);
            if (!match) throw new Error('Expected a single-line API schema array');
            const schemas = JSON.parse(match[1]);
            if (!schemas.includes('prm')) schemas.push('prm');
            line = `schemas = ${JSON.stringify(schemas)}`;
            sawSchemas = true;
        }
        if (/^\s*enable_signup\s*=/.test(line)) line = 'enable_signup = false';
        lines.push(line);
    }
    if (!sawProject || !sawSchemas) throw new Error('Missing required config fields');
    const config = `${lines.join('\n').trimEnd()}\n\n[db.seed]\nenabled = false\n\n[db.migrations]\nschema_paths = []\n`;
    // All inputs are validated and read before the first write. Exclusive creation
    // refuses existing targets, including symlinks; failures leave evidence intact.
    await mkdir(target);
    const staged = join(target, 'supabase');
    await mkdir(staged);
    await writeFile(join(staged, 'config.toml'), config, { flag: 'wx' });
    for (const [folder, files] of [['migrations', migrations], ['tests', tests]]) {
        const destination = join(staged, folder);
        await mkdir(destination);
        for (const [name, contents] of files) {
            await writeFile(join(destination, name), contents, { flag: 'wx' });
        }
    }
}

main().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
});
