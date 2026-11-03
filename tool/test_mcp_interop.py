# Requires Python with mcp==1.30.0, Dart and Node.js 20+. Runs an isolated fixture.
import asyncio
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess
from mcp import ClientSession, StdioServerParameters
from mcp.client.streamable_http import streamablehttp_client
from mcp.client.stdio import stdio_client

PROJECT=Path(__file__).resolve().parent.parent
TOKEN=secrets.token_urlsafe(32)

async def verify(read,write,label):
    async with ClientSession(read,write) as session:
        initialization=await session.initialize()
        assert initialization.serverInfo.name=='coriander-player'
        found=await session.list_tools()
        assert {t.name for t in found.tools}=={'get_player_state','resume_playback','pause_playback'}
        result=await session.call_tool('resume_playback',{})
        assert not result.isError and result.structuredContent['playing'] is True
        result=await session.call_tool('get_player_state',{})
        assert result.structuredContent['playing'] is True
        result=await session.call_tool('pause_playback',{})
        assert result.structuredContent['playing'] is False
        print(f'PASS official Python MCP SDK: {label} initialization, tools/list, resume/state/pause',flush=True)

async def main():
    env=dict(os.environ,CORIANDER_MCP_TEST_TOKEN=TOKEN)
    dart=shutil.which('dart')
    if not dart or not shutil.which('node'):
        raise RuntimeError('Dart and Node.js 20+ must be available on PATH')
    command=[dart,'run','tool/mcp_protocol_probe.dart']
    if os.name=='nt':command=['cmd.exe','/d','/c',*command]
    process=subprocess.Popen(command,cwd=PROJECT,env=env,stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,
        creationflags=subprocess.CREATE_NO_WINDOW if os.name=='nt' else 0)
    try:
        line=await asyncio.wait_for(asyncio.to_thread(process.stdout.readline),45)
        if not line:raise RuntimeError(process.stderr.read()[-1000:])
        port=json.loads(line)['port']
        url=f'http://127.0.0.1:{port}/mcp'
        async with streamablehttp_client(url,headers={'Authorization':'Bearer '+TOKEN}) as streams:
            await verify(streams[0],streams[1],'Streamable HTTP')
        params=StdioServerParameters(command=shutil.which('node'),args=[str(PROJECT/'tool/coriander-mcp-stdio.mjs')],
            env=dict(os.environ,CORIANDER_MCP_TOKEN=TOKEN,CORIANDER_MCP_URL=url))
        async with stdio_client(params) as streams:
            await verify(streams[0],streams[1],'stdio bridge')
    finally:
        process.stdin.close()
        try:process.wait(timeout=10)
        except subprocess.TimeoutExpired:process.kill();process.wait()

asyncio.run(main())
