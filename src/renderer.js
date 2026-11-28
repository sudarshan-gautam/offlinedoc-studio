const TAB_META = {
  compress: {
    eyebrow: '✦ Local PDF Engine',
    title: 'PDF Compressor',
    desc: 'Shrink PDFs to an exact target size (e.g. under 100 KB) or balanced quality.',
    hint: 'PDF',
    filters: [{ name: 'PDF Files', extensions: ['pdf'] }]
  },
  rmbg: {
    eyebrow: '✦ On-device AI',
    title: 'Background Remover',
    desc: 'Remove backgrounds into clean transparent PNGs — 100% offline on your Mac.',
    hint: 'PNG, JPG, JPEG, WEBP, HEIC',
    filters: [{ name: 'Images', extensions: ['png', 'jpg', 'jpeg', 'webp', 'heic', 'bmp', 'tiff'] }]
  },
  pdf2img: {
    eyebrow: '✦ High-DPI Renderer',
    title: 'PDF → Image',
    desc: 'Export PDF pages as crisp PNG or JPEG images, with optional KB size limits.',
    hint: 'PDF',
    filters: [{ name: 'PDF Files', extensions: ['pdf'] }]
  },
  office: {
    eyebrow: '✦ Local Office Converter',
    title: 'Word / Excel → PDF',
    desc: 'Convert .docx, .xlsx, .xls, and .csv files to clean PDFs offline.',
    hint: 'DOCX, XLSX, XLS, CSV',
    filters: [{ name: 'Office Files', extensions: ['docx', 'xlsx', 'xls', 'csv'] }]
  }
};

let activeTab = 'compress';
let selectedPath = null;

const dropzone = document.getElementById('dropzone');
const selectedFileEl = document.getElementById('selectedFile');
const resultBox = document.getElementById('resultBox');
const themeSelect = document.getElementById('themeSelect');

function applyTheme(mode) {
  if (mode === 'auto') {
    const prefersDark = window.matchMedia('(prefers-color-scheme: dark)').matches;
    document.documentElement.dataset.theme = prefersDark ? 'dark' : 'light';
  } else {
    document.documentElement.dataset.theme = mode;
  }
  localStorage.setItem('offlinedoc_theme', mode);
}

const savedTheme = localStorage.getItem('offlinedoc_theme') || 'dark';
themeSelect.value = savedTheme;
applyTheme(savedTheme);
themeSelect.onchange = () => applyTheme(themeSelect.value);

function fmtSize(bytes) {
  if (bytes < 1000) return `${bytes} B`;
  if (bytes < 1000 * 1000) return `${(bytes / 1000).toFixed(1)} KB`;
  return `${(bytes / (1000 * 1000)).toFixed(2)} MB`;
}

function setFile(filePath) {
  selectedPath = filePath;
  if (filePath) {
    selectedFileEl.textContent = filePath.split('/').pop();
    selectedFileEl.classList.remove('hidden');
  } else {
    selectedFileEl.classList.add('hidden');
  }
  document.querySelectorAll('.primary-btn').forEach((b) => {
    b.disabled = !filePath;
  });
  resultBox.className = 'result';
  resultBox.innerHTML = '';
}

function switchTab(tab) {
  activeTab = tab;
  document.querySelectorAll('.nav-btn').forEach((b) => b.classList.toggle('active', b.dataset.tab === tab));
  document.querySelectorAll('.controls').forEach((c) => c.classList.add('hidden'));
  document.getElementById(`ctrl-${tab}`).classList.remove('hidden');
  document.getElementById('eyebrowText').textContent = TAB_META[tab].eyebrow;
  document.getElementById('tabTitle').textContent = TAB_META[tab].title;
  document.getElementById('tabDesc').textContent = TAB_META[tab].desc;
  document.getElementById('dropHint').textContent = TAB_META[tab].hint;
  setFile(null);
}

document.querySelectorAll('.nav-btn').forEach((btn) => {
  btn.onclick = () => switchTab(btn.dataset.tab);
});

dropzone.onclick = async () => {
  const picked = await window.offlineDoc.pickFile(TAB_META[activeTab].filters);
  if (picked) setFile(picked);
};

dropzone.addEventListener('dragover', (e) => {
  e.preventDefault();
  dropzone.classList.add('drag');
});
dropzone.addEventListener('dragleave', () => dropzone.classList.remove('drag'));
dropzone.addEventListener('drop', (e) => {
  e.preventDefault();
  dropzone.classList.remove('drag');
  const f = e.dataTransfer.files[0];
  if (f) {
    const p = window.offlineDoc.getPathForFile(f);
    if (p) setFile(p);
  }
});

function showResult(ok, html) {
  resultBox.className = `result show ${ok ? 'ok' : 'err'}`;
  resultBox.innerHTML = html;
  resultBox.querySelectorAll('[data-reveal]').forEach((btn) => {
    btn.onclick = () => window.offlineDoc.revealInFinder(btn.dataset.reveal);
  });
}

async function runTask(btn, fn) {
  if (!selectedPath) return;
  const oldText = btn.textContent;
  btn.disabled = true;
  btn.textContent = 'Processing...';
  try {
    await fn();
  } catch (err) {
    showResult(false, `<strong>Error:</strong> ${err.message}`);
  } finally {
    btn.disabled = false;
    btn.textContent = oldText;
  }
}

document.getElementById('runCompress').onclick = (e) =>
  runTask(e.currentTarget, async () => {
    const preset = document.getElementById('compressPreset').value;
    const targetKb = document.getElementById('compressTargetKb').value;
    const res = await window.offlineDoc.compressPdf({ inputPath: selectedPath, preset, targetKb });
    const savedPct = res.originalBytes ? Math.round((1 - res.compressedBytes / res.originalBytes) * 100) : 0;
    showResult(
      true,
      `<div><strong>PDF Compressed!</strong> (${fmtSize(res.originalBytes)} → ${fmtSize(res.compressedBytes)}, ${savedPct}% smaller)</div>
       <div class="result-row">
         <span>${res.output}</span>
         <button class="reveal-btn" data-reveal="${res.output}">Show in Finder</button>
       </div>`
    );
  });

document.getElementById('runRmbg').onclick = (e) =>
  runTask(e.currentTarget, async () => {
    const mode = document.getElementById('rmbgMode').value;
    const res = await window.offlineDoc.removeBg({ inputPath: selectedPath, mode });
    showResult(
      true,
      `<div><strong>Background Removed!</strong> (Mode: ${res.modeUsed}, ${res.width}×${res.height}, ${fmtSize(res.bytes)})</div>
       <div class="result-row">
         <span>${res.output}</span>
         <button class="reveal-btn" data-reveal="${res.output}">Show in Finder</button>
       </div>
       <img class="preview-img" src="file://${encodeURI(res.output)}?t=${Date.now()}" />`
    );
  });

document.getElementById('runPdf2Img').onclick = (e) =>
  runTask(e.currentTarget, async () => {
    const format = document.getElementById('imgFormat').value;
    const dpi = document.getElementById('imgDpi').value;
    const targetKb = document.getElementById('imgTargetKb').value;
    const res = await window.offlineDoc.pdfToImage({ inputPath: selectedPath, format, dpi, targetKb });
    const rows = res.pages
      .map(
        (p) => `<div class="result-row">
          <span>Page ${p.page}: ${p.path.split('/').pop()} (${p.width}×${p.height}, ${fmtSize(p.bytes)})</span>
          <button class="reveal-btn" data-reveal="${p.path}">Show in Finder</button>
        </div>`
      )
      .join('');
    showResult(true, `<div><strong>Converted ${res.pages.length} page(s)!</strong></div>${rows}`);
  });

document.getElementById('runOffice').onclick = (e) =>
  runTask(e.currentTarget, async () => {
    const res = await window.offlineDoc.officeToPdf({ inputPath: selectedPath });
    showResult(
      true,
      `<div><strong>Converted to PDF!</strong> (${fmtSize(res.pdfBytes)})</div>
       <div class="result-row">
         <span>${res.output}</span>
         <button class="reveal-btn" data-reveal="${res.output}">Show in Finder</button>
       </div>`
    );
  });
