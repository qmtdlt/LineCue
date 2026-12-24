#!/usr/bin/env python3
"""Command-line entry point for the LineCue Codex skill."""

import argparse
import json
import os
import sys
from pathlib import Path
from zipfile import BadZipFile

import delivery
import jobs
from filelock import Timeout


def main(argv=None):
    parser = argparse.ArgumentParser(description="随句 EPUB 有声书生产工具")
    commands = parser.add_subparsers(dest="action", required=True)
    prepare = commands.add_parser("prepare", help="只读解析 EPUB，准备独立任务")
    prepare.add_argument("epub", type=Path)
    for action, help_text in [
        ("status", "查看进度和目录"),
        ("preview", "选择 OpenAI 或 Gemini 后生成三份 AI 试听"),
        ("run", "开始或恢复生产，沿用已选服务、模型和音色"),
        ("stage", "将完整素材写入本机 Drive 同步目录"),
        ("verify", "从 stdin 接收插件核验结果，复核后清理任务"),
    ]:
        cmd = commands.add_parser(action, help=help_text)
        cmd.add_argument("job")
        if action in {"preview", "run"}:
            cmd.add_argument(
                "--provider",
                choices=("openai", "gemini"),
                help="试听或跳过试听直接制作时必填，续作沿用已选服务",
            )
        if action == "preview":
            cmd.add_argument("--voices", nargs=3, help="同一服务的三种音色")
        elif action == "run":
            cmd.add_argument("--voice", help="首次运行必填，续作沿用已确认音色")
            cmd.add_argument("--batch", action="store_true", help="使用 Gemini 批量生成，续作时自动沿用")
            cmd.add_argument("--pilot", action="store_true", help="仅试制前两个待合成的批量片段")
            cmd.add_argument(
                "--once", action="store_true", help="推进一轮批量任务后退出，不等待下一次查询"
            )
            cmd.add_argument(
                "--retry-failed",
                action="store_true",
                help="仅在用户明确要求重新尝试已达上限的片段时使用",
            )
        elif action == "stage":
            cmd.add_argument("--shelf", type=Path, required=True, help="已存在的本地书架同步目录")
            cmd.add_argument("--folder", help="使用指定书籍文件夹名")
    args = parser.parse_args(argv)
    if args.action == "prepare":
        return jobs.prepare(args.epub.expanduser())
    job = jobs.location(args.job)
    if not job.is_dir():
        raise ValueError("找不到本地任务")
    if args.action == "status":
        return jobs.status(job)
    with jobs.lock(job):
        if args.action == "stage":
            return delivery.stage(job, args.shelf, args.folder)
        if args.action == "verify":
            return delivery.verify(job, json.load(sys.stdin))
        import production

        if args.action == "preview":
            return production.preview(job, args.voices, provider=args.provider)
        return production.run(
            job,
            args.voice,
            args.retry_failed,
            provider=args.provider,
            batch=args.batch,
            pilot=args.pilot,
            once=args.once,
        )


if __name__ == "__main__":
    os.umask(0o077)
    try:
        print(json.dumps(main(), ensure_ascii=False, indent=2))
    except Timeout:
        sys.exit("已有进程在操作这个任务，请先查看 status")
    except (ValueError, KeyError, TypeError, OSError, RuntimeError, BadZipFile) as exc:
        sys.exit(f"操作未完成 · {exc}")
