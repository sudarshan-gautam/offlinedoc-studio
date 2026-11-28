const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('offlineDoc', {
  getPathForFile: (file) => webUtils.getPathForFile(file),
  pickFile: (filters) => ipcRenderer.invoke('dialog:pickFile', filters),
  pickFolder: () => ipcRenderer.invoke('dialog:pickFolder'),
  revealInFinder: (filePath) => ipcRenderer.invoke('shell:reveal', filePath),
  compressPdf: (opts) => ipcRenderer.invoke('tool:compressPdf', opts),
  pdfToImage: (opts) => ipcRenderer.invoke('tool:pdfToImage', opts),
  removeBg: (opts) => ipcRenderer.invoke('tool:removeBg', opts),
  officeToPdf: (opts) => ipcRenderer.invoke('tool:officeToPdf', opts)
});
