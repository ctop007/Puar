export const releaseTitle = '桌面端发布说明';
export const releaseLines = Object.freeze([
  '这次更新改进了导出与恢复。',
  '发布前请逐项核对。',
  '核对安装包、签名与版本号。',
  '保留上一次可用配置，确认恢复步骤。',
  '归档本次联调记录，并附上验收结果。',
  '签名通过后，准备内部测试包。',
  '若发布中断，从已核验的包重新开始。',
  '回到发布清单，补齐本次交付记录。',
]);
export const releaseText = [releaseTitle, ...releaseLines].join('\n');
