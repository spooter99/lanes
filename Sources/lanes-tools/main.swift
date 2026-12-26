// lanes-tools: gives an agent that leads a project in Lanes its tools (start a chat, read one, …).
//
// The agent's own program starts it and talks MCP with it over its input and output. It knows nothing by
// itself: each call goes to the running Lanes over a socket in Lanes' private folder, with the secret Lanes
// made for that one conversation (LANES_TOOLS_SOCKET, LANES_TOOLS_SECRET).
import LanesTools

ToolProgram.run()
