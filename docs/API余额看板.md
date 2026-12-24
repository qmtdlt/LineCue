# 随句 API 余额

看板只看 OpenAI 和 Gemini 的 API 资金。两家分别列出美元金额和到期日，不把赠金重复加进总余额。隐藏金额时，明细和余额比例也会隐藏。

## 用 Chrome 刷新

1. 在同一 Chrome 配置中登录 [OpenAI Billing](https://platform.openai.com/settings/organization/billing/overview) 和 [Google AI Studio Billing](https://aistudio.google.com/billing)。确认默认显示的是要查的组织和结算账号。看板无法根据语音密钥反查账号。
2. 在 Chrome 的「扩展程序 → 管理扩展程序」中开启「开发者模式」，点「加载已解压的扩展程序」，选择含有 `manifest.json` 的 [quota 目录](../quota)。只加载可信的本地代码。可以将审核过的目录复制到仓库外再加载，避免随代码更新而变动。
3. 首次安装会打开看板。之后在扩展菜单点「随句 · API 余额」。打开看板或点「刷新余额」时，扩展会临时打开三个后台标签，读取 OpenAI 概览、额度明细和 Gemini 结算页。查询时请留在看板。切到查询标签会中止对应读取并保留该标签。
4. 若更新失败，检查卡片上的更新时间，点「官方账单」确认登录、组织和站点权限，再回来看板刷新。更换账号后请等本次读取成功，失败时保留的上次记录可能来自先前的账号。

扩展依据网页上可见的字段读取金额。官方页面改版、语言或币种变化可能影响识别。页面不提供余额时不按费用推算。仅在逐笔金额之和与对应余额一致时展示该组明细。到期日按官网标示，剩余天数按本地日历计算。

## 余额和赠金

- **OpenAI** 取 [概览](https://platform.openai.com/settings/organization/billing/overview) 的 API credit balance。已计入的赠金包含在内。[Credit grants](https://platform.openai.com/settings/organization/billing/credit-grants) 仅取 Available 行的剩余金额、原始金额和到期日。忽略礼品卡钱包、本月费用和用量统计。见 [OpenAI 账单说明](https://help.openai.com/en/articles/10478918-reviewing-api-usage-and-costs)。
- **Gemini** 主金额只显示预付余额（Credit balance 或 Available credits）。符合条件的 GCP 赠金（eligible GCP credits）单列，预付账号需保有正的预付余额才能抵扣。仅读到赠金时，主金额提示「未读到预付余额」或「未开通预付」。不把充值记录、账户花费上限、应付款或免费请求次数当作余额。见 [Gemini 预付及抵扣说明](https://aistudio.google.com/docs/billing#prepay)。

## 手动导入与隐私

直接用浏览器打开 [index.html](../quota/index.html) 时点「导入余额」，扩展内点「从账单导入」。选择服务，复制官网上的余额标题和金额到输入框，按「更新本机记录」。OpenAI 复制 API credit balance 和下一行金额。Gemini 复制 Credit balance 和下一行金额，另起一行粘贴带 eligible GCP credits 的赠金金额。不要粘贴密钥或付款信息。手动导入会替换该服务的记录，未提供明细时只显示本次能确认的字段。

扩展仅在上面的三个账单页面及 AI Studio 直接嵌入的 Google Payments 余额页响应看板查询。1.0.1 版增加对 `payments.google.com` 内嵌余额页的匹配，升级后请在 Chrome 中重新加载扩展。内嵌页脚本会核对父页面来源，仅返回余额数字。Google 页面有赠金时会展开只读明细，不开通预付、不购买、不修改账单设置。无需本机服务、API 密钥、Cookie 读取权限或付费模型调用。只把解析出的金额、日期、预付状态、更新时间和显示偏好等保存在浏览器本地。普通网页与扩展使用各自的本地存储，记录不会自动互通。请勿在共用浏览器配置中保存私人账单。

## 验证与资源

运行 `node --test tests/test_quota_*.js` 检查字段识别、逐笔金额核对、来源限制、读取失败和标签接管。测试使用虚构数据。手动验收时在同一浏览器对照两家官方页面，核实「刷新余额」后时间变化、金额一致、失效额度未计入。

品牌图标取自 [Lobe Icons](https://github.com/lobehub/lobe-icons) 1.107.0（[许可](../quota/assets/lobe-icons-LICENSE.txt)），界面图标取自 [Tabler Icons](https://github.com/tabler/tabler-icons) 3.61.0（[许可](../quota/assets/tabler-LICENSE.txt)）。随句图标沿用 iOS 项目资源。
