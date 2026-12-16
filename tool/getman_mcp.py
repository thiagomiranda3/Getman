"""Optional stdio bridge for an active Getman desktop MCP session.

Set GETMAN_MCP_PORT and GETMAN_MCP_TOKEN in the client environment.
Uses only the Python 3 standard library. Never follows redirects or proxies.
"""
import http.client
import json
import os
import sys


def main():
    token = os.environ.get("GETMAN_MCP_TOKEN", "")
    try:
        port = int(os.environ.get("GETMAN_MCP_PORT", ""))
        if not 0 < port <= 65535 or not token:
            raise ValueError
    except ValueError:
        sys.exit("Set GETMAN_MCP_PORT and GETMAN_MCP_TOKEN for this session.")

    headers = {
        "Authorization": "Bearer " + token,
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
    }
    for line in sys.stdin.buffer:
        if not line.strip():
            continue
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
        try:
            payload = json.loads(line)
            conn.request("POST", "/mcp", line, headers)
            reply = conn.getresponse()
            if reply.status == 202:
                continue
            if reply.status != 200:
                sys.exit("Getman refused this session. Check the port and token.")
            message = json.loads(reply.read())
            if payload.get("method") == "initialize" and "result" in message:
                headers["MCP-Protocol-Version"] = message["result"]["protocolVersion"]
            sys.stdout.write(json.dumps(message) + "\n")
            sys.stdout.flush()
        except (OSError, http.client.HTTPException, ValueError, KeyError):
            sys.exit("Could not communicate with the local Getman session.")
        finally:
            conn.close()


if __name__ == "__main__":
    main()
