#!/usr/bin/env python3
"""Read-only vault inventory. Write the private manifest and a verified backup outside all source roots."""
import argparse
from collections import defaultdict
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import unicodedata
from urllib.parse import unquote


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def inventory(root):
    entries = {}
    def fail(error):
        raise error
    for folder, dirs, files in os.walk(root, onerror=fail):
        for name in sorted(dirs + files):
            path = Path(folder) / name
            mode = path.lstat().st_mode
            info = {'mode': stat.S_IMODE(mode)}
            if stat.S_ISLNK(mode):
                info.update(kind='symlink', target=os.readlink(path))
            elif stat.S_ISREG(mode):
                info.update(kind='file', sha256=digest(path), bytes=path.stat().st_size)
            elif stat.S_ISDIR(mode):
                info.update(kind='directory')
            else:
                raise ValueError('Unsupported special file in vault')
            entries[path.relative_to(root).as_posix()] = info
    return entries


def norm(s):
    return unicodedata.normalize('NFC', s).casefold()


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('vault', 'research-notes', 'pdf-root', 'pilot', 'roadmap', 'output'):
        p.add_argument('--' + arg, type=Path, required=True)
    a = p.parse_args()
    vault, notes, pdfs, pilot, roadmap, output = [x.resolve(strict=False) for x in
        (a.vault, a.research_notes, a.pdf_root, a.pilot, a.roadmap, a.output)]
    if not ((vault/'.obsidian').is_dir() and notes.is_relative_to(vault) and roadmap.is_relative_to(notes)
            and roadmap.is_file() and pilot.is_dir() and pilot.is_relative_to(pdfs)):
        raise ValueError('Verify vault root, roadmap and pilot selection')
    if any(output.is_relative_to(x) or x.is_relative_to(output) for x in (vault, pdfs)):
        raise ValueError('Output must be outside and separate from the vault and research root')
    os.umask(0o077)
    output.mkdir(parents=True, exist_ok=True)
    run = output / datetime.now().strftime('%Y%m%d-%H%M%S-%f')
    run.mkdir()
    backup = run/'Vault backup'
    before = inventory(vault)
    subprocess.run(['/usr/bin/ditto', '--rsrc', '--extattr', '--acl', str(vault), str(backup)], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if before != inventory(backup) or before != inventory(vault):
        raise RuntimeError('Backup verification failed or vault changed during copy. Repeat before migration.')
    (run/'checksums.json').write_text(json.dumps(before, ensure_ascii=False, indent=2))
    relnotes = notes.relative_to(vault).as_posix() + '/'
    relroad = roadmap.relative_to(vault).as_posix()
    names = defaultdict(list)
    for path, info in before.items():
        if info['kind'] == 'file':
            names[norm(Path(path).name)].append(path)
            if path.endswith('.md'):
                names[norm(Path(path).stem)].append(path)
    allpaths = {norm(x): x for x in before}
    links = defaultdict(list)
    issues = []
    for path in before:
        if not path.lower().endswith('.md') or before[path]['kind'] != 'file':
            continue
        body = (backup/path).read_text(encoding='utf-8-sig')
        body = re.sub(r'(?ms)^\s*```.*?^\s*```[^\n]*|`[^`\n]*`|<!--.*?-->', '', body)
        targets = re.findall(r'\[\[([^\]\n]+)\]\]', body)
        targets += [x or y for x,y in re.findall(r'\]\(\s*(?:<([^>]+)>|([^\s)]+))(?:\s+["\'][^)]*)?\)',body)]
        for raw in targets:
            raw = raw.split('|',1)[0].strip()
            if raw.startswith('#') or not raw:
                continue
            target = unquote(raw.split('#',1)[0])
            if not target or re.match(r'^[a-zA-Z][\w+.-]*:', target):
                continue
            found = []
            for direct in [os.path.normpath(str(Path(path).parent / target)), target.lstrip('/')]:
                for dest in [direct,direct+'.md']:
                    if norm(dest) in allpaths:
                        found = [allpaths[norm(dest)]]
                        break
                if found:
                    break
            if not found: found = names.get(norm(target), [])
            if len(found) == 1: links[path].append(found[0])
            else: issues.append({'source':path,'target':target,'status':'ambiguous' if found else 'unresolved','candidates':found})
    reachable = {relroad}
    stack = [relroad]
    while stack:
        for target in links[stack.pop()]:
            if target not in reachable:
                reachable.add(target)
                stack.append(target)
    # Only directory metadata of Finder originals is needed. Avoid hydrating iCloud placeholders.
    def fail(error): raise error
    finder_files = []
    directories = []
    for folder, dirs, files in os.walk(pdfs, onerror=fail):
        dirs[:] = [d for d in dirs if not d.startswith('.') and not (Path(folder)/d).is_symlink()]
        if (Path(folder)/'library.sqlite').exists():
            dirs[:]=[]
            continue
        directories.append(Path(folder).relative_to(pdfs))
        finder_files += [Path(folder)/f for f in files if f.lower().endswith('.pdf') and not (Path(folder)/f).is_symlink()]
    def key(value): return re.sub(r'[^\w]+','',norm(value))
    finder_names = defaultdict(list)
    for path in finder_files:
        finder_names[key(path.stem)].append(str(path.relative_to(pdfs)))
    potential = []
    for path in before:
        if not (path.startswith(relnotes) and path.endswith('.md')): continue
        bases = [Path(path).stem]+[Path(t).stem for t in links[path] if t.lower().endswith('.pdf')]
        hits = sorted({pdf for name in bases for pdf in finder_names.get(key(name),[])})
        if hits: potential.append({'note':path,'finder_paths':hits,'reason':'normalized basename or linked PDF name; review identity'})
    byhash = defaultdict(list)
    for path,info in before.items():
        if info['kind']=='file': byhash[info['sha256']].append(path)
    proposed_dirs = sorted({(Path(relnotes)/d).as_posix() for d in directories if d.is_relative_to(pilot.relative_to(pdfs))})
    pilot_mirror = (Path(relnotes) / pilot.relative_to(pdfs)).as_posix()
    template_dir = pilot_mirror + '/Templates'
    template_files = [template_dir + '/' + name + '.md' for name in ('Research Material', 'Analysis Note')]
    repairs = [p for p in proposed_dirs if norm(p) in allpaths and before[allpaths[norm(p)]]['kind']!='directory']
    config = {}
    for name in ('app.json','templates.json','core-plugins.json','community-plugins.json','appearance.json'):
        configpath=backup/'.obsidian'/name
        if configpath.is_file():
            value=json.loads(configpath.read_text())
            if name=='app.json':
                value={k:value[k] for k in ('alwaysUpdateLinks','attachmentFolderPath','newLinkFormat','useMarkdownLinks','newFileLocation') if k in value}
            config[name]=value
    manifest = {'vault':str(vault),'notes_root':str(notes),'research_root':str(pdfs),'pilot':str(pilot),
        'verified_backup':str(backup),'verification':'Full vault. Two source walks and one backup walk agree for file SHA-256, byte lengths, modes, symlink targets and directory names. ditto preserved ACLs and extended attributes.',
        'preserve':sorted(before),'archive':[], 'archive_policy':'No file proven disposable. An approved archive would live alongside the backup under Archive/<vault-relative path>. Keep independent notes active.',
        'roadmap':relroad,'roadmap_direct':sorted(set(links[relroad])),'roadmap_dependencies':sorted(reachable),
        'existing_note_candidates':potential,'potential_broken_links':issues,'internal_links':dict(links),
        'configuration':config,'templates':[s for s in before if 'template' in norm(s)],
        'configuration_files':[s for s in before if s.startswith('.obsidian/')],
        'existing_identical_files':[v for v in byhash.values() if len(v)>1],
        'ambiguous_basenames':{k:v for k,v in names.items() if len(v)>1},
        'finder_pdfs':[str(x.relative_to(pdfs)) for x in finder_files],
        'create_after_approval':[x for x in proposed_dirs if norm(x) not in allpaths],
        'pilot_mapping':{'registered_root':str(pilot),'vault':str(vault),'mirror':pilot_mirror},
        'optional_template_directory':[template_dir] if norm(template_dir) not in allpaths else [],
        'create_template_files':[p for p in template_files if norm(p) not in allpaths],
        'preserve_existing_templates':[p for p in template_files if norm(p) in allpaths],
        'note_naming_review':'Review actual title and library_id locally when indexing is approved. Basenames are provisional matching evidence.',
        'destination_conflicts':repairs,'verify_before_apply':'Repeat inventory after closing the vault. Recheck hashes and resolve link candidates, duplicate basenames and destinations.',
        'rollback':'Stop writers. Restore the complete verified backup with ditto to a fresh sibling folder. Compare its tree against checksums.json before selecting that recovered vault. Retain original and any post-backup edits separately.'}
    (run/'dry-run-manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2))
    print(json.dumps({'run':str(run),'backup_files':sum(x['kind']=='file' for x in before.values()),
        'research_notes':sum(s.startswith(relnotes) and s.endswith('.md') for s in before),
        'pilot_pdfs':sum(s.is_relative_to(pilot) for s in finder_files),
        'roadmap_direct':len(set(links[relroad])),'roadmap_closure':len(reachable),
        'note_candidates':len(potential),'link_flags':len(issues),'archive':0,'create':len(manifest['create_after_approval'])}))


if __name__ == '__main__':
    main()
