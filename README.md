# 听书（ting-reader）

自用的 iPhone 听书阅读器：配合电脑上「音谷 + IndexTTS」生成的多人有声书，边听边看，当前句高亮，念完一页自动翻页。

- 书由电脑上的 `导出到app.bat`（make_appbook.py）导出：`book.json` + 每章 `NNNN.json`（正文、每句位置和时间）+ `NNNN.m4a`
- GitHub Actions 自动编译无签名 ipa，发布在 Releases 的 `latest` 里，用爱思助手签名后安装
- 每次编译还会在模拟器里用示例书截图，也放在 Release 里
