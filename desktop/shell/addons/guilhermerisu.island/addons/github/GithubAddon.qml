import QtQuick
import ".."

// The past year's GitHub and GitLab contributions as one graph: `show github`
// (SUPER + G).
Addon {
  id: githubAddon
  views: [{ name: "github", width: 808, padding: 32, component: githubView }]
  Component {
    id: githubView
    GithubView { host: githubAddon.host; active: githubAddon.host.view === "github" }
  }
}
