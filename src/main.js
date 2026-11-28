const { app, BrowserWindow, dialog, ipcMain, shell } = require('electron');
const { execFile } = require('child_process');
const fs = require('fs');
const path = require('path');
const mammoth = require('mammoth');
const XLSX = require('xlsx');

function getNativeBinPath() {
  const devPath = path.join(__dirname, '..', 'bin', 'offlinedoc-native');
  if (fs.existsSync(devPath)) return devPath;
  return path.join(process.resourcesPath, 'bin', 'offlinedoc-native');
}

function runNative(args) {
  return new Promise((resolve, reject) => {
    const bin = getNativeBinPath();
    execFile(bin, args, { maxBuffer: 20 * 1024 * 1024 }, (err, stdout, stderr) => {
      if (err) {
        return reject(new Error(stderr?.trim() || err.message));
      }
      try {
        resolve(JSON.parse(stdout.trim()));
      } catch (parseErr) {
        reject(new Error(`Invalid native output: ${stdout || stderr}`));
      }
    });
  });
}

function createWindow() {
  const win = new BrowserWindow({
    width: 1020,
    height: 700,
    minWidth: 820,
    minHeight: 580,
    titleBarStyle: 'hiddenInset',
    backgroundColor: '#0f172a',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false
    }
  });
  win.loadFile(path.join(__dirname, 'index.html'));
}

app.whenReady().then(() => {
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

ipcMain.handle('dialog:pickFile', async (_ev, filters) => {
  const res = await dialog.showOpenDialog({
    properties: ['openFile'],
    filters: filters || []
  });
  return res.canceled ? null : res.filePaths[0];
});

ipcMain.handle('dialog:pickFolder', async () => {
  const res = await dialog.showOpenDialog({
    properties: ['openDirectory', 'createDirectory']
  });
  return res.canceled ? null : res.filePaths[0];
});

ipcMain.handle('shell:reveal', async (_ev, filePath) => {
  if (filePath) shell.showItemInFolder(filePath);
});

ipcMain.handle('tool:compressPdf', async (_ev, { inputPath, preset, targetKb }) => {
  const parsed = path.parse(inputPath);
  const outPath = path.join(parsed.dir, `${parsed.name}_compressed.pdf`);
  let dpi = 130;
  let quality = 0.65;
  let maxBytes = 0;

  if (targetKb && Number(targetKb) > 0) {
    maxBytes = Math.floor(Number(targetKb) * 1000);
    dpi = 140;
    quality = 0.72;
  } else if (preset === 'extreme') {
    dpi = 96;
    quality = 0.42;
  } else if (preset === 'balanced') {
    dpi = 130;
    quality = 0.65;
  } else {
    dpi = 175;
    quality = 0.82;
  }

  return runNative(['compress-pdf', inputPath, outPath, String(dpi), String(quality), String(maxBytes)]);
});

ipcMain.handle('tool:pdfToImage', async (_ev, { inputPath, format, dpi, targetKb }) => {
  const parsed = path.parse(inputPath);
  const outDir = parsed.dir;
  const fmt = format === 'png' ? 'png' : 'jpg';
  const maxBytes = targetKb && Number(targetKb) > 0 ? Math.floor(Number(targetKb) * 1000) : 0;
  return runNative(['pdf2img', inputPath, outDir, fmt, String(dpi || 150), '0.88', String(maxBytes)]);
});

ipcMain.handle('tool:removeBg', async (_ev, { inputPath, mode }) => {
  const parsed = path.parse(inputPath);
  const outPath = path.join(parsed.dir, `${parsed.name}_transparent.png`);
  return runNative(['rmbg', inputPath, outPath, mode || 'auto']);
});

function escapeHtml(s) {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

ipcMain.handle('tool:officeToPdf', async (_ev, { inputPath }) => {
  const parsed = path.parse(inputPath);
  const ext = parsed.ext.toLowerCase();
  const outPath = path.join(parsed.dir, `${parsed.name}.pdf`);
  let bodyHtml = '';
  let landscape = false;

  if (ext === '.docx') {
    const res = await mammoth.convertToHtml({ path: inputPath });
    bodyHtml = `<article class="doc">${res.value}</article>`;
  } else if (ext === '.xlsx' || ext === '.xls' || ext === '.csv') {
    const wb = XLSX.readFile(inputPath);
    landscape = true;
    const sections = wb.SheetNames.map((name) => {
      const ws = wb.Sheets[name];
      const rows = XLSX.utils.sheet_to_json(ws, { header: 1, defval: '' });
      const trs = rows
        .map((row, idx) => {
          const tag = idx === 0 ? 'th' : 'td';
          const cells = row.map((c) => `<${tag}>${escapeHtml(c)}</${tag}>`).join('');
          return `<tr>${cells}</tr>`;
        })
        .join('');
      return `<section class="sheet"><h2>${escapeHtml(name)}</h2><table>${trs}</table></section>`;
    });
    bodyHtml = sections.join('<div class="page-break"></div>');
  } else {
    throw new Error(`Unsupported Office format: ${ext}`);
  }

  const fullHtml = `<!DOCTYPE html>
<html>
<head>
<meta charset="UTF-8" />
<style>
  @page { margin: 16mm; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; color: #111827; font-size: 11.5pt; line-height: 1.55; margin: 0; }
  .doc img { max-width: 100%; height: auto; }
  .doc table, .sheet table { border-collapse: collapse; width: 100%; margin: 10px 0; font-size: 9.5pt; }
  th, td { border: 1px solid #d1d5db; padding: 5px 8px; text-align: left; word-break: break-word; }
  th { background: #f3f4f6; font-weight: 600; }
  h1, h2, h3 { color: #0f172a; margin-top: 14px; }
  .page-break { page-break-after: always; }
</style>
</head>
<body>${bodyHtml}</body>
</html>`;

  const printWin = new BrowserWindow({
    show: false,
    webPreferences: { offscreen: true }
  });

  try {
    await printWin.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(fullHtml)}`);
    const pdfBuf = await printWin.webContents.printToPDF({
      printBackground: true,
      landscape,
      pageSize: 'A4'
    });
    fs.writeFileSync(outPath, pdfBuf);
    const origBytes = fs.statSync(inputPath).size;
    return {
      output: outPath,
      originalBytes: origBytes,
      pdfBytes: pdfBuf.length
    };
  } finally {
    printWin.destroy();
  }
});
