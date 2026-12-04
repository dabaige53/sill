import type { z } from "zod/v4";
import type { create } from "../../../contracts/cloud.ts";

export const cardAuthoringFixtures: z.input<typeof create>[] = [
	{
		type: "task",
		title: "确认更新后的报价",
		tasks: [{ id: "confirm-total", text: "回复发件人，确认附件里的新报价" }],
		due: Date.parse("2026-11-02T10:00:00-05:00"),
		sources: [{ name: "工作邮箱", kind: "mail" }],
	},
	{
		type: "article",
		title: "小庭院也能收集雨水：三步搭起一套低成本系统",
		summary:
			"作者在 20 平方米的庭院里用一个周末搭好雨水收集，讲清选桶、接管、过滤三步，第一年省下约三成浇水用量。",
		url: "https://example.com/garden/rainwater",
		authors: [
			{
				name: "庭院观察",
			},
			{
				name: "林青",
			},
		],
		publishedAt: "2026-10-20T08:30:00+08:00",
		images: ["https://example.com/garden/rainwater-cover.jpg"],
		tags: ["庭院", "雨水"],
		body: "## 为什么要收集雨水\n\n我家庭院只有 20 平方米，夏天每周要浇三次水。屋顶每年接到的雨水，远比花园用掉的多。\n\n## 第一步：选桶\n\n选 200 升带盖的食品级储水桶，深色桶身能减少藻类。\n\n- 桶底垫高 30 厘米，方便接水龙头\n- 留出溢流口，接回排水沟\n\n## 第二步：接管\n\n在落水管离地 1 米处装分流器，雨水先进桶，满了再走原来的管道。\n\n## 第三步：过滤\n\n分流器自带滤网，每月清一次落叶就够了。\n\n> 雨水不经处理不能饮用，只用来浇花和洗工具。\n\n## 第一年的结果\n\n1. 浇水用量少了约三成\n2. 夏季连续晴天超过两周时，储水会用完",
		sources: [
			{
				name: "庭院观察网站",
				kind: "web",
			},
		],
	},
	{
		type: "digest",
		title: "本周雨水收集资料的三个共识",
		summary: "5 份资料都建议先装分流器再选桶；储水桶要遮光；冬季前必须排空。",
		body: "## 结论\n\n- 先装分流器，再按屋顶面积选桶（文章、视频都这样建议）\n- 储水桶放背阴处或选深色桶，减少藻类\n- 气温低于 0 度前排空水管\n\n## 分歧\n\n- 是否需要二级过滤：播客认为浇花不需要，文章建议加装\n\n## 下一步\n\n- 量一下屋顶面积，再决定买 200 升还是 300 升的桶",
		tags: ["雨水"],
		sources: [
			{
				name: "助手整理",
				kind: "agent",
			},
		],
	},
	{
		type: "event",
		title: "产品评审",
		start: 1793685600000,
		end: 1793689200000,
		location: "3 楼会议室 A",
		people: ["林青", "吴同", "陈默"],
		meeting: {
			name: "线上会议",
			url: "https://example.com/meeting/review",
			code: "482 913 557",
		},
		body: "## 议程\n\n1. 演示当前流程（10 分钟）\n2. 逐项确认验收条件（30 分钟）\n3. 定排期（20 分钟）\n\n## 会前准备\n\n- 阅读评审材料",
		sources: [
			{
				name: "工作日历",
				kind: "calendar",
			},
		],
	},
	{
		type: "file",
		title: "产品评审材料",
		summary: "评审用的 3 份文件，以 PDF 定稿为准。",
		files: [
			{
				name: "产品评审材料-定稿.pdf",
				mimeType: "application/pdf",
				sizeBytes: 482304,
				modifiedAt: "2026-10-30T17:20:00+08:00",
				url: "https://example.com/files/review-final.pdf",
			},
			{
				name: "验收条件.xlsx",
				mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
				sizeBytes: 18944,
				modifiedAt: "2026-10-29",
				url: "https://example.com/files/acceptance.xlsx",
			},
			{
				name: "流程演示.mp4",
				mimeType: "video/mp4",
				sizeBytes: 36700160,
				url: "https://example.com/files/demo.mp4",
			},
		],
		body: "## 文件说明\n\n- 产品评审材料-定稿.pdf：会上讲的版本\n- 验收条件.xlsx：每项条件和例子\n- 流程演示.mp4：3 分钟操作录屏",
		sources: [
			{
				name: "团队网盘",
				kind: "folder",
			},
		],
	},
	{
		type: "mail",
		title: "周五评审材料请提前阅读",
		summary: "林青请你在周五 14:00 评审前看完附件，并确认范围和验收条件两项。",
		authors: [
			{
				name: "林青",
			},
		],
		publishedAt: "2026-10-30T09:12:00+08:00",
		body: "你好，\n\n周五下午的产品评审材料已经整理好，请在会前阅读附件。\n\n需要你确认：\n- 本轮范围是否包含导出功能\n- 验收条件是否需要补充示例\n\n有问题直接回复这封邮件。\n\n林青",
		files: [
			{
				name: "产品评审材料.pdf",
				url: "https://example.com/files/review.pdf",
				mimeType: "application/pdf",
				sizeBytes: 482304,
			},
		],
		sources: [
			{
				name: "工作邮箱",
				kind: "mail",
			},
		],
	},
	{
		type: "media",
		media: "video",
		title: "雨水收集桶的安装演示",
		summary: "12 分钟看完从落水管分流到储水桶的完整安装，适合第一次动手的人。",
		url: "https://www.youtube.com/watch?v=example1234",
		images: ["https://example.com/video/rainwater-thumb.jpg"],
		duration: 720,
		authors: [
			{
				name: "庭院手作",
			},
		],
		publishedAt: "2026-10-18",
		chapters: [
			{
				start: 0,
				title: "需要的材料",
			},
			{
				start: 95,
				title: "安装分流器",
			},
			{
				start: 410,
				title: "连接储水桶",
			},
			{
				start: 640,
				title: "试水和检查",
			},
		],
		body: "## 节目笔记\n\n- 分流器装在离地 1 米处\n- 储水桶要留溢流口\n\n## 提到的资料\n\n- [分流器安装说明](https://example.com/manual/diverter)",
		sources: [
			{
				name: "庭院手作",
				kind: "youtube",
			},
		],
	},
	{
		type: "media",
		media: "podcast",
		title: "小庭院的雨水计划",
		summary: "两位主持人聊城市小庭院怎么收集和储存雨水，后半段讨论了冬季防冻。",
		url: "https://example.com/episodes/12",
		audioUrl: "https://example.com/audio/12.mp3",
		duration: 1860,
		authors: [
			{
				name: "庭院电台",
			},
			{
				name: "林青",
			},
		],
		publishedAt: "2026-10-20",
		chapters: [
			{
				start: 0,
				title: "开场",
			},
			{
				start: 240,
				title: "收集",
			},
			{
				start: 960,
				title: "储存",
			},
			{
				start: 1500,
				title: "冬季防冻",
			},
		],
		transcript: [
			{
				start: 0,
				text: "欢迎收听庭院电台，今天聊小庭院的雨水。",
			},
			{
				start: 240,
				text: "先说收集，关键是落水管的分流。",
			},
		],
		body: "## 节目笔记\n\n- 储水桶放在背阴处可以减少藻类\n- 气温低于 0 度前要排空水管",
		sources: [
			{
				name: "庭院电台",
				kind: "podcast",
			},
		],
	},
	{
		type: "note",
		title: "评审时先演示结果，再讲实现",
		summary: "上周两次评审都卡在实现细节上，下次先给大家看用户能完成什么。",
		body: "评审会的前五分钟决定了讨论方向。先演示用户能完成的事，大家讨论的就是体验；先讲实现，讨论就会陷进细节。\n\n## 依据\n\n- 周二的评审先讲了数据结构，40 分钟没谈到界面\n- 周四先演示了流程，15 分钟就定下了范围\n\n## 下一步\n\n下次评审把演示放在第一项。",
		tags: ["评审", "工作方法"],
		sources: [
			{
				name: "用户记录",
				kind: "capture",
			},
		],
	},
	{
		type: "photo",
		title: "十月的海岸线",
		summary: "傍晚退潮后的海岸，三张从北往南拍，礁石露出水面。",
		images: [
			"https://example.com/photos/coast-1.jpg",
			"https://example.com/photos/coast-2.jpg",
			"https://example.com/photos/coast-3.jpg",
		],
		publishedAt: "2026-10-12",
		location: "东海岸步道",
		body: "退潮在 17:40 左右，礁石能走到第二块。",
		sources: [
			{
				name: "家庭相册",
				kind: "photos",
			},
		],
	},
	{
		type: "pr",
		title: "导出结果增加字段说明",
		summary: "等你审阅：导出文件新增字段说明表，3 项检查全部通过。",
		url: "https://github.com/example/project/pull/42",
		body: "## 改动\n\n- 导出的 CSV 首行后增加字段说明\n- 说明文字与界面文案共用一份来源\n\n## 验证\n\n导出 3 种类型的卡片，用表格软件打开核对表头。\n\n## 需要关注\n\n字段说明的顺序是否和界面一致。",
		sources: [
			{
				name: "example/project",
				kind: "github",
			},
		],
		pullRequest: {
			repository: "example/project",
			number: 42,
			state: "open",
			observedAt: "2026-10-30T10:00:00+08:00",
			headBranch: "docs/export-fields",
			baseBranch: "main",
			reviewRequested: true,
			reviewers: [
				{
					login: "wu",
					decision: "pending",
				},
			],
			checks: [
				{
					name: "lint",
					status: "completed",
					conclusion: "success",
				},
				{
					name: "test",
					status: "completed",
					conclusion: "success",
				},
				{
					name: "build",
					status: "completed",
					conclusion: "success",
				},
			],
			additions: 48,
			deletions: 6,
			changedFiles: 3,
		},
	},
	{
		type: "reminder",
		title: "提交评审材料",
		due: 1793613600000,
		project: {
			name: "产品评审",
		},
		body: "用周四定稿的版本，不要发草稿。",
		sources: [
			{
				name: "提醒事项",
				kind: "reminders",
			},
		],
	},
	{
		type: "suggestion",
		title: "评审前为每项验收条件补一个例子",
		summary: "上次评审有两项条件理解不一致，补上例子能少开一次会。",
		body: "## 建议\n\n在评审材料里，每项验收条件下面加一个真实操作的例子。\n\n## 理由\n\n上次评审记录里，「导出完整」和「提醒准时」两项各有两种理解，最后加开了一次会。\n\n## 适用条件\n\n条件已经很具体、没有歧义时可以跳过。",
		sources: [
			{
				name: "助手整理",
				kind: "agent",
			},
		],
	},
	{
		type: "task",
		title: "准备周五产品评审",
		tasks: [
			{
				id: "scope",
				text: "整理本轮需求范围",
			},
			{
				id: "acceptance",
				text: "为每项验收条件写一个实际例子",
			},
			{
				id: "demo",
				text: "录一段 3 分钟的流程演示",
			},
			{
				id: "send",
				text: "周四 18:00 前把材料发给参会人",
			},
		],
		due: 1793872800000,
		project: {
			name: "产品评审",
		},
		body: "## 完成条件\n\n参会人会前能看完材料，评审时只讨论未确认的问题。\n\n## 背景\n\n上次评审因为验收条件理解不一致，多开了一次会。",
		state: {
			taskDone: ["scope"],
		},
		sources: [
			{
				name: "用户安排",
				kind: "capture",
			},
		],
	},
];
