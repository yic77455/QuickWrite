# 1.6.8

## 紧急修复

- 紧急修复一个大纲编辑器的重要BUG，该BUG会导致：焦点节点被滚出视口后，点击当前视口内的可见节点无法转移光标。
> 这个BUG是1.6.5版本在解决`修复大纲编辑器部分情况下无法从文本选区扩散到节点选区的问题`这个BUG时带来的，直到今天更新了1.6.7后我才发现，所以火速加更了一个版本。

## 以下是1.6.7版本的更新日志，防止有用户从1.6.6直接跳到了该版本，不知道更新了什么，再贴一遍：

### 新增

- 设定图谱新增折叠功能，可将卡片收起，只显示标题栏；

### 优化

- 优化部分输入法在正文编辑器中的拼音组合态样式，以及候选词框的定位逻辑，提升输入体验；
- 新增 IME 退格停顿优化，避免部分输入法在删空拼音后误删正文；
- 移动端拼音组字期间不再反复触发改动检测与自动保存，组字结束后统一提交；
- 设定图谱中未使用的锚点现在将自动隐藏，悬停或连线时才显示；

### 修复

- 解决了某些输入法在输入时会出现首帧跳动的问题；
- 修复大纲编辑器会将部分输入法在输入时的拼音组字计入撤销栈的问题；
- 修复安卓端连接物理键盘时部分输入法候选栏不跟随光标的问题；
- 修复移动端正文编辑器获得焦点时，返回键无法返回书架的问题。

## 下载

| 设备/平台 | 默认地址 | 备用地址 |
|-------|-------|-------|
| Windows | [下载](https://cnb.cool/yic77455/QuickWrite/-/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-windows-x64.exe) | [下载](https://github.com/yic77455/QuickWrite/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-windows-x64.exe) |
| macOS | [下载](https://cnb.cool/yic77455/QuickWrite/-/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-macos-universal.dmg) | [下载](https://github.com/yic77455/QuickWrite/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-macos-universal.dmg) |
| Linux | [下载](https://cnb.cool/yic77455/QuickWrite/-/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-linux-amd64.deb) | [下载](https://github.com/yic77455/QuickWrite/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-linux-amd64.deb) |
| Android | [下载](https://cnb.cool/yic77455/QuickWrite/-/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-android.apk) | [下载](https://github.com/yic77455/QuickWrite/releases/download/v{{VERSION}}/quick-write-{{VERSION}}-android.apk) |

> Linux 和 macOS 平台版本尚处于测试阶段，如果在使用过程中遇到问题，请及时反馈。
