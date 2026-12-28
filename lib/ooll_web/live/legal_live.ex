defmodule OollWeb.LegalLive do
  @moduledoc "Public Terms of Service and Privacy Policy pages."
  use OollWeb, :live_view

  @contact "hello@ooll.space"
  @updated "28 December 2026"

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, contact: @contact, updated: @updated)}
  end

  @impl true
  def render(%{live_action: :terms} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} shell={:page}>
      <div class="page-narrow">
        <div class="page-lead">
          <div class="path-mono">legal</div>
          <.hlabel icon="note" tag="h1">Terms of Service</.hlabel>
          <p>Last updated: {@updated}</p>
        </div>
        <article class="card form-card fgrid" style="gap:14px">
          <p class="t-sm fg2">
            Welcome to ooll.space. By creating an account or using the site, you agree to these terms.
          </p>
          <h2>Your account</h2>
          <p class="t-sm fg2">
            You must give true information when you sign up. You are responsible for what is posted from your account and for keeping your password safe. You must be old enough to use the site under the law where you live.
          </p>
          <h2>Your content</h2>
          <p class="t-sm fg2">
            You keep the rights to what you post. By posting, you give ooll.space a licence to show, store and share that content on the site. Do not post content that is illegal, that you do not have the right to post, or that harasses other people.
          </p>
          <h2>GitHub profiles</h2>
          <p class="t-sm fg2">
            We may show public information from GitHub profiles as unclaimed profiles. A profile is marked as unclaimed until the owner proves it is theirs with GitHub sign-in. The owner can ask us to remove a profile or block it from the site.
          </p>
          <h2>Acceptable use</h2>
          <p class="t-sm fg2">
            Do not spam, scrape at a rate that harms the site, probe for security holes, or try to access accounts that are not yours.
          </p>
          <h2>Termination</h2>
          <p class="t-sm fg2">
            We may remove content or close an account that breaks these terms.
          </p>
          <h2>No warranty</h2>
          <p class="t-sm fg2">
            The site is provided as it is. We do not promise that it will always be available or free of errors. We are not liable for content posted by users.
          </p>
          <h2>Changes</h2>
          <p class="t-sm fg2">
            We may change these terms. If we do, we will post the new date at the top of this page.
          </p>
          <h2>Contact</h2>
          <p class="t-sm fg2">
            Questions about these terms: <.link href={"mailto:" <> @contact} class="link">{@contact}</.link>
          </p>
          <p class="t-xs muted">
            See also <.link navigate={~p"/privacy"} class="link">Privacy Policy</.link>.
          </p>
        </article>
      </div>
    </Layouts.app>
    """
  end

  def render(%{live_action: :privacy} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} shell={:page}>
      <div class="page-narrow">
        <div class="page-lead">
          <div class="path-mono">legal</div>
          <.hlabel icon="note" tag="h1">Privacy Policy</.hlabel>
          <p>Last updated: {@updated}</p>
        </div>
        <article class="card form-card fgrid" style="gap:14px">
          <p class="t-sm fg2">
            This policy explains what ooll.space collects, why, and the choices you have.
          </p>
          <h2>What we collect</h2>
          <p class="t-sm fg2">
            Account details such as your name, username, email and profile picture. Content you post, such as projects, inputs, comments and messages. Basic technical data, such as IP address and browser type, to keep the site safe and to limit abuse.
          </p>
          <h2>Sign in with Google or GitHub</h2>
          <p class="t-sm fg2">
            If you sign in with Google or GitHub, we receive your email address, public profile name and avatar from that provider. We use them only to create or open your account. We do not post on your behalf. When you claim a GitHub profile, we read your numeric GitHub user ID from the GitHub API to confirm that the profile is yours.
          </p>
          <h2>Public GitHub profiles and activity</h2>
          <p class="t-sm fg2">
            We may import public GitHub profile and repository information. We collect public fields only: GitHub numeric ID, username, name, bio, avatar, location (if public), public repository names, descriptions, languages, topics, stars, releases and public commit metadata. We do not access private repositories or hidden email addresses. We do not send email to imported people.
          </p>
          <p class="t-sm fg2">
            Imported profiles show a grey unclaimed badge until the owner claims them with GitHub sign-in. Claiming proves control of the GitHub account. It does not add the verified check.
          </p>
          <p class="t-sm fg2">
            We refresh public profile data every few weeks. We check releases and commits for active public repositories about every 12 hours. Automated feed entries are labelled "GitHub activity · Automatically generated" and always link to the original GitHub source. A claimed owner can turn automated posts off in settings.
          </p>
          <p class="t-sm fg2">
            Anyone can ask us to remove or block a profile or repository. Use the "Report or request removal" button on the profile, or email us. A blocked identity or repository is not imported again and its entries are hidden.
          </p>
          <h2>Cookies</h2>
          <p class="t-sm fg2">
            We use only the cookies needed to keep you signed in and to protect forms. We do not use advertising cookies.
          </p>
          <h2>How we use your data</h2>
          <p class="t-sm fg2">
            To run the site, show your profile and content, send account emails you ask for, prevent abuse, and improve the service.
          </p>
          <h2>Sharing</h2>
          <p class="t-sm fg2">
            We do not sell your personal data. We share it only with services that host the site or send our email, and only as needed to run them, or when the law requires it.
          </p>
          <h2>Your choices</h2>
          <p class="t-sm fg2">
            You can edit your profile and content in settings, or close your account. To ask for a copy of your data or to have it removed, contact us.
          </p>
          <h2>Security and retention</h2>
          <p class="t-sm fg2">
            We keep your data while your account is open or as needed to run the site. We take steps to protect it, but no service is fully secure.
          </p>
          <h2>Contact</h2>
          <p class="t-sm fg2">
            Privacy questions: <.link href={"mailto:" <> @contact} class="link">{@contact}</.link>
          </p>
          <p class="t-xs muted">
            See also <.link navigate={~p"/terms"} class="link">Terms of Service</.link>.
          </p>
        </article>
      </div>
    </Layouts.app>
    """
  end
end
