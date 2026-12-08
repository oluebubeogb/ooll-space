# Optional demo data (FITTapp & friends) for local development and demos.
#
#   mix ooll.demo                                  # dev
#   bin/ooll rpc "Ooll.Release.seed_demo()"        # inside the production container
#
# Never runs automatically. Everyone gets the password "demo-password-2026".
# Re-running is a no-op once the demo users exist.

import Ecto.Query

alias Ooll.{
  Repo,
  Accounts,
  Projects,
  Inputs,
  Threads,
  Spaces,
  Messages,
  Orgs,
  Feeds,
  Genres,
  Media
}

alias Ooll.Accounts.User
alias Ooll.Projects.{Project, ProjectMember}
alias Ooll.Inputs.Input
alias Ooll.Threads.Comment

defmodule DemoSeed do
  def ago(opts) do
    secs =
      Keyword.get(opts, :m, 0) * 60 + Keyword.get(opts, :h, 0) * 3600 +
        Keyword.get(opts, :d, 0) * 86_400

    DateTime.utc_now(:second) |> DateTime.add(-secs, :second)
  end

  def image_dir, do: Application.app_dir(:ooll, "priv/demo/images")
end

if Repo.exists?(from u in User, where: u.username == "tunde") do
  IO.puts("Demo data already present, nothing to do.")
else
  # One transaction: a failure leaves the database untouched, so it can simply be re-run.
  Repo.transaction(
    fn ->
      password = "demo-password-2026"

      people = [
        {"tunde", "Tunde Bakare", "Lagos", "NG", "c0", true, "person",
         "Building FITTapp, fitness for Nigerian gyms. Daily inputs.", ["Founder", "Flutter"]},
        {"ifeoma", "Ifeoma Nwosu", "Enugu", "NG", "c4", true, "person",
         "Product designer. Big tap targets, small screens.", ["Designer"]},
        {"kwabena", "Kwabena Osei", "Accra", "GH", "c1", false, "person",
         "Backend engineer. Offline-first everything.", ["Backend engineer"]},
        {"wanjiru", "Wanjiru Kamau", "Nairobi", "KE", "c2", false, "person",
         "Personal trainer running Saturday classes in Nairobi.", ["Trainer"]},
        {"sipho", "Sipho Ndlovu", "Johannesburg", "ZA", "c3", false, "person",
         "Runner and wearables tinkerer.", ["Tester"]},
        {"fitnaija", "Fit Naija Gyms", "Abuja", "NG", "c6", true, "org",
         "A network of 14 gyms across Abuja and Lagos.", ["Partner"]},
        {"chidi", "Chidi Eze", "Onitsha", "NG", "c5", false, "person",
         "Android dev on a budget phone, on purpose.", ["Android"]},
        {"segun", "Segun Alabi", "Ibadan", "NG", "c9", false, "person",
         "Ankara trader. Asks the hard pricing questions.", ["Trader"]},
        {"ngozi", "Ngozi Iheanacho", "Lagos", "NG", "c11", false, "person",
         "Field tests things in real shops.", ["Researcher"]},
        {"kemi", "Kemi Adeyemi", "Lagos", "NG", "c0", true, "person",
         "Building PayMe Small, a pocket POS for market traders.", ["Founder", "Payments"]},
        {"mwangi", "Joseph Mwangi", "Nairobi", "KE", "c8", true, "person",
         "ShambaLink: farm to city market in 12 hours.", ["Founder", "Logistics"]},
        {"thabo", "Thabo Molefe", "Johannesburg", "ZA", "c3", false, "person",
         "LoadShare. Filling empty truck miles.", ["Founder"]},
        {"wale", "Wale Johnson", "Lagos", "NG", "c10", true, "person",
         "Angel investor. Payments, logistics, health.", ["Investor"]},
        {"amaka", "Amaka Obi", "Abuja", "NG", "c7", false, "person",
         "ClinicQueue: USSD queue tickets for clinics.", ["Founder"]},
        {"zainab", "Zainab Lawal", "Abuja", "NG", "c4", false, "person", "Gym manager in Abuja.",
         ["Operations"]},
        {"bayode", "Bayode Okunola", "Lagos", "NG", "c10", true, "person", "Leads Harth Studio.",
         ["Studio lead"]},
        {"blessing", "Blessing Okafor", "Enugu", "NG", "c11", false, "person",
         "Illustrator and brand designer. ThreadHaus.", ["Designer"]}
      ]

      u =
        for {username, name, city, cc, color, verified, kind, headline, roles} <- people,
            into: %{} do
          {:ok, user} =
            Accounts.register_user(%{
              "name" => name,
              "username" => username,
              "email" => "#{username}@demo.ooll.space",
              "password" => password
            })

          user =
            user
            |> Ecto.Changeset.change(
              confirmed_at: DemoSeed.ago(d: 30),
              location: city,
              country: cc,
              avatar_color: "c" <> String.trim_leading(color, "c"),
              verified: verified,
              kind: kind,
              headline: headline,
              roles: roles,
              is_investor: username == "wale",
              bio: headline,
              skills: roles
            )
            |> Repo.update!()

          {username, user}
        end

      IO.puts("users: #{map_size(u)}")

      store = fn file, alt ->
        {:ok, meta} = Media.store(Path.join(DemoSeed.image_dir(), file), :input)
        Map.put(meta, :alt, alt)
      end

      project = fn owner, attrs, days_ago ->
        {:ok, p} = Projects.create_project(u[owner], attrs)
        p |> Ecto.Changeset.change(inserted_at: DemoSeed.ago(d: days_ago)) |> Repo.update!()
      end

      add_member = fn p, who, title ->
        Repo.insert!(%ProjectMember{
          project_id: p.id,
          user_id: u[who].id,
          role: "contributor",
          title: title
        })

        n = Repo.aggregate(from(m in ProjectMember, where: m.project_id == ^p.id), :count)
        Repo.update_all(from(x in Project, where: x.id == ^p.id), set: [contributors_count: n])
      end

      fitt =
        project.(
          "tunde",
          %{
            "title" => "FITTapp",
            "pitch" =>
              "A fitness app for Nigerian gyms and home workouts. Offline plans, coaching audio in Yoruba, Igbo, Hausa and Pidgin, and Paystack for trainers.",
            "description" => """
            FITTapp gives gym members and home trainers **offline workout plans** that work on budget Android phones.

            - Coaching audio in Yoruba, Igbo, Hausa and Pidgin
            - Rep counter with big tap targets and haptics
            - Trainers get paid through Paystack
            - Water reminders, rest timers and a five-minute home workout

            We're testing with 40 people across six gyms in Lagos and Abuja.
            """,
            "stage" => "beta",
            "version_tag" => "v0.6",
            "location" => "Lagos",
            "country" => "NG",
            "roles_text" =>
              "Flutter engineer - offline sync and audio\nNutrition advisor - Nigerian meal plans"
          },
          13
        )

      add_member.(fitt, "ifeoma", "design")
      add_member.(fitt, "kwabena", "backend")

      payme =
        project.(
          "kemi",
          %{
            "title" => "PayMe Small",
            "pitch" =>
              "A pocket POS for informal traders in Lagos markets. Offline receipts, Paystack when the network comes back.",
            "description" =>
              "Market traders lose sales when card terminals need signal. PayMe Small prints receipts offline, queues card payments and settles through Paystack when the network returns. Built for provisions shops, market stalls and mobile vendors.",
            "stage" => "prototype",
            "version_tag" => "v0.3",
            "location" => "Lagos",
            "country" => "NG",
            "roles_text" =>
              "Android engineer - Kotlin, Bluetooth printers\nGrowth - market associations in Lagos"
          },
          21
        )

      shamba =
        project.(
          "mwangi",
          %{
            "title" => "ShambaLink",
            "pitch" =>
              "Moves farm produce from Central Kenya to city markets in under 12 hours, with WhatsApp status updates for growers.",
            "description" =>
              "ShambaLink coordinates farmers, aggregators and truck drivers so fresh produce reaches Nairobi markets the same day. Growers get WhatsApp updates at every handover, and buyers see delivery windows before they order.",
            "stage" => "live",
            "version_tag" => "v1.1",
            "location" => "Nairobi",
            "country" => "KE",
            "roles_text" => "Ops lead - Nairobi\nBuyer partnerships - Nairobi markets"
          },
          41
        )

      loadshare =
        project.(
          "thabo",
          %{
            "title" => "LoadShare",
            "pitch" =>
              "Shared truck space for SME freight on the Joburg–Durban corridor. Fill empty miles and cut diesel cost.",
            "description" =>
              "Small businesses pay for half-empty trucks. LoadShare lets SMEs book part loads on trucks already running the Joburg–Durban corridor, with split-load bidding and live tracking.",
            "stage" => "prototype",
            "version_tag" => "v0.5",
            "location" => "Johannesburg",
            "country" => "ZA",
            "roles_text" => "Growth cofounder"
          },
          22
        )

      threadhaus =
        project.(
          "blessing",
          %{
            "title" => "ThreadHaus",
            "pitch" =>
              "Wholesale ankara and aso-oke for small fashion brands, delivered from Aba and Lagos.",
            "description" =>
              "ThreadHaus is a wholesale fabric catalogue for small fashion brands and tailors, with delivery from Aba and Lagos and transparent pricing per yard.",
            "stage" => "early",
            "version_tag" => "v0.2",
            "location" => "Enugu",
            "country" => "NG",
            "roles_text" => "Fashion buyer\nBackend engineer"
          },
          30
        )

      clinic =
        project.(
          "amaka",
          %{
            "title" => "ClinicQueue",
            "pitch" =>
              "Queue tickets for public clinics by USSD, so patients wait at home instead of on the bench.",
            "description" =>
              "Patients dial a short code, get a queue number and an SMS when they're five people away. Works on any phone, no smartphone needed. Piloting with two clinics in Abuja and Enugu.",
            "stage" => "beta",
            "version_tag" => "v0.9",
            "location" => "Abuja",
            "country" => "NG",
            "roles_text" => "Clinician advisor"
          },
          31
        )

      gympass =
        project.(
          "tunde",
          %{
            "title" => "GymPass Lite",
            "pitch" =>
              "Pay-per-visit gym access across partner gyms in Lagos, paid by transfer or card.",
            "stage" => "early",
            "location" => "Lagos",
            "country" => "NG"
          },
          9
        )

      IO.puts("projects created")

      # ---------------------------------------------------------------- inputs
      input = fn who, p, attrs, when_, opts ->
        images = Keyword.get(opts, :images, [])
        {:ok, i} = Inputs.create_input(u[who], p, attrs, images)

        changes = [inserted_at: when_, updated_at: when_]

        changes =
          if sid = opts[:short_id], do: Keyword.put(changes, :short_id, sid), else: changes

        Repo.update_all(from(x in Input, where: x.id == ^i.id), set: changes)
        Repo.update_all(from(x in Project, where: x.id == ^p.id), set: [last_input_at: when_])
        Repo.get!(Input, i.id)
      end

      fitt_updates = [
        {12, "Day 1: the plan",
         "Starting FITTapp in public. Offline workout plans for Nigerian gyms, with coaching audio in local languages."},
        {11, "Paper prototype tested at a Yaba gym",
         "Eight people tried the paper version. Everyone skipped the onboarding questions, so they're gone."},
        {10, "Rep counter v1",
         "A big button that counts reps. Simple, but people liked hearing the count in Pidgin."},
        {9, "Yoruba audio cues recorded",
         "Recorded 40 cues with a coach from Surulere. Igbo and Hausa next."},
        {8, "Paystack for trainers",
         "Trainers can now take payment for a monthly plan. Settlement lands next day."},
        {7, "Five-minute home workout",
         "A no-equipment routine for people who can't make it to the gym. It's the most-used screen so far."},
        {6, "Rest timer with a loud beep",
         "Gyms are noisy. The rest timer now vibrates and beeps."}
      ]

      for {d, title, body} <- fitt_updates do
        input.(
          "tunde",
          fitt,
          %{"title" => title, "body" => body, "kind" => "update"},
          DemoSeed.ago(d: d, h: 3),
          []
        )
      end

      i_c0v8 =
        input.(
          "tunde",
          fitt,
          %{
            "title" => "First 40 testers onboarded across Lagos and Abuja",
            "body" =>
              "Forty testers across six gyms are now on the beta. The most-used screen is the five-minute home workout. The least used is the one I spent a week on. Lesson noted.",
            "kind" => "milestone"
          },
          DemoSeed.ago(d: 3, h: 2),
          short_id: "c0v8b5n2"
        )

      i_a1s2 =
        input.(
          "sipho",
          fitt,
          %{
            "title" => "Any plans for heart-rate wearables?",
            "body" =>
              "I can test with a Garmin and a cheap Xiaomi band in Johannesburg. A lot of runners here would use this if the data came in automatically.",
            "kind" => "question"
          },
          DemoSeed.ago(d: 3),
          short_id: "a1s2d3f4"
        )

      i_5tz8 =
        input.(
          "kwabena",
          fitt,
          %{
            "title" => "Workouts now save offline and merge when data returns",
            "body" =>
              "Moved the plan sync to a queue. If a gym loses signal mid-session, the workout is stored on the phone and merged on the next connection with no duplicates.",
            "kind" => "fix",
            "changes_text" =>
              "+ offline queue for workout saves\n+ merge on reconnect, last write wins per set\n- blocking spinner on save"
          },
          DemoSeed.ago(d: 2),
          short_id: "5tz81hfe"
        )

      i_x7b2 =
        input.(
          "ifeoma",
          fitt,
          %{
            "title" => "A bigger rep counter for sweaty thumbs",
            "body" =>
              "The rep counter button is now 72px with a haptic tick. I tested it with wet hands after a run and mis-taps dropped from nine in ten reps to one.",
            "kind" => "design"
          },
          DemoSeed.ago(d: 1),
          short_id: "x7b2c4dn",
          images: [store.("situps.jpg", "A woman doing sit-ups on a gym mat after a run")]
        )

      i_m4n6 =
        input.(
          "wanjiru",
          fitt,
          %{
            "title" => "Swahili cues would open up East Africa",
            "body" =>
              "Ran FITTapp with my Saturday class in Nairobi. They loved the rep counter. Half of them switched off the audio because the cues were in Pidgin, so Swahili would be a big unlock.",
            "kind" => "field-test"
          },
          DemoSeed.ago(h: 5),
          short_id: "m4n6b7vc",
          images: [store.("yoga.jpg", "A person stretching outdoors at sunrise")]
        )

      water_images = [
        store.("reminder.jpg", "FITTapp reminder: Time to drink water, every 90 minutes"),
        store.("bottle.jpg", "A plain green water bottle"),
        store.("water1.jpg", "Water pouring into a glass"),
        store.("gym1.jpg", "Dumbbell rack in a brightly lit gym"),
        store.("kettles.jpg", "Free weights in a sunlit gym corner"),
        store.("yoga.jpg", "A person stretching at sunrise")
      ]

      i_98ue =
        input.(
          "tunde",
          fitt,
          %{
            "title" => "Water reminders are live",
            "body" =>
              "Shipped water reminders today, every 90 minutes by default. Three testers at a gym in Yaba said the nudge was the first thing they actually followed.\n\nI also removed the email wall, so a workout now starts in two taps. Next up is an interval picker, because Wanjiru in Nairobi is right that a 90 minute default doesn't suit every session.",
            "kind" => "update",
            "version_tag" => "v0.6",
            "changes_text" =>
              "+ water reminders, every 90 min by default\n+ Yoruba and Pidgin cues for the rep counter\n- email wall before the first workout"
          },
          DemoSeed.ago(h: 2),
          short_id: "98ueh2xw",
          images: water_images
        )

      i_k3m9 =
        input.(
          "ngozi",
          payme,
          %{
            "title" => "Tested it at my aunt's provisions shop in Surulere",
            "body" =>
              "Receipts printed even when the network dropped twice during the test. She took Paystack card once signal came back. Not perfect: the day-end tally needs a bigger font for her eyes.",
            "kind" => "field-test"
          },
          DemoSeed.ago(h: 3),
          short_id: "k3m9p0qa"
        )

      input.(
        "kemi",
        payme,
        %{
          "title" => "Added Paystack checkout",
          "body" =>
            "Traders can take card when the stall has signal. Offline sales queue up and settle later.",
          "kind" => "release",
          "version_tag" => "v0.3",
          "changes_text" =>
            "+ Paystack checkout\n+ offline payment queue\n- manual settlement screen"
        },
        DemoSeed.ago(h: 7),
        []
      )

      i_q2w9 =
        input.(
          "segun",
          threadhaus,
          %{
            "title" => "Is the wholesale catalogue really cheaper than Balogun?",
            "body" =>
              "Pricing three ankara pieces against my usual Balogun supplier, ThreadHaus came out about 6% higher once delivery is added. Happy to be proven wrong.",
            "kind" => "question"
          },
          DemoSeed.ago(h: 6),
          short_id: "q2w9e8rt"
        )

      input.(
        "mwangi",
        shamba,
        %{
          "title" => "Day 41: driver ETA now works on low-signal roads",
          "body" =>
            "ETAs now come from the last known GPS point plus road speed, so growers still get an update when the driver drops off the network.",
          "kind" => "update"
        },
        DemoSeed.ago(h: 5),
        short_id: "c18e04b9"
      )

      input.(
        "thabo",
        loadshare,
        %{
          "title" => "Day 22: split-load bidding goes to five carriers",
          "body" =>
            "A part load now goes out to five carriers at once. The first to accept gets it, and the SME sees the price before confirming.",
          "kind" => "update"
        },
        DemoSeed.ago(d: 1),
        short_id: "b04d19a7"
      )

      input.(
        "amaka",
        clinic,
        %{
          "title" => "USSD queue tickets work with no smartphone",
          "body" =>
            "Patients dial *347*22#, get a number and an SMS when they're five away. 212 tickets issued at the Enugu pilot this week.",
          "kind" => "milestone"
        },
        DemoSeed.ago(d: 1, h: 4),
        short_id: "7hj3k9lz"
      )

      input.(
        "tunde",
        gympass,
        %{
          "title" => "Three partner gyms signed",
          "body" =>
            "Pay-per-visit works at three gyms in Yaba, Lekki and Ikeja. Transfers confirm in under a minute.",
          "kind" => "milestone"
        },
        DemoSeed.ago(d: 4),
        []
      )

      IO.puts("inputs created")

      # ---------------------------------------------------------------- thread on 98ueh2xw
      c = fn who, inp, parent, body, mins_ago ->
        {:ok, cm} = Threads.create_comment(u[who], inp, parent && parent.id, %{"body" => body})
        t = DemoSeed.ago(m: mins_ago)

        Repo.update_all(from(x in Comment, where: x.id == ^cm.id),
          set: [inserted_at: t, updated_at: t]
        )

        cm
      end

      likes = fn %{__struct__: mod, id: id}, l, d ->
        Repo.update_all(from(x in mod, where: x.id == ^id),
          set: [likes_count: l, dislikes_count: d]
        )
      end

      w1 =
        c.(
          "wanjiru",
          i_98ue,
          nil,
          "The 90 minute default feels right. My clients forget water completely during long sessions. Could the interval follow the length of the workout?",
          70
        )

      t1 =
        c.(
          "tunde",
          i_98ue,
          w1,
          "Good call. I'll add an interval picker in v0.7 with 45, 60 and 90. That becomes Day 15.",
          65
        )

      w2 =
        c.(
          "wanjiru",
          i_98ue,
          t1,
          "Perfect. I'll test it with my Saturday class and report back.",
          52
        )

      k1 =
        c.(
          "kwabena",
          i_98ue,
          t1,
          "I can do the picker on the backend side tonight. The reminder schedule lives in one table, so it's a small change.",
          60
        )

      t2 = c.("tunde", i_98ue, k1, "Do it. I'll review in the morning and tag v0.7 after.", 58)

      i1 =
        c.(
          "ifeoma",
          i_98ue,
          t2,
          "I'll mock the picker so it matches the rep counter's big tap targets.",
          55
        )

      c.("kwabena", i_98ue, i1, "Send it over, I'll wire it up.", 50)

      ch =
        c.(
          "chidi",
          i_98ue,
          nil,
          "Does this work on low-end Android? My Tecno phone kills background apps after a minute.",
          50
        )

      if1 =
        c.(
          "ifeoma",
          i_98ue,
          ch,
          "Reminders use the system alarm, not a background service, so Tecno and Infinix should behave. Tell us if not.",
          40
        )

      c.(
        "chidi",
        i_98ue,
        ch,
        "Tried it for an hour on my Tecno Spark. Two reminders came through on time.",
        35
      )

      c.("segun", i_98ue, ch, "Same on an Infinix Hot 12.", 30)
      c.("zainab", i_98ue, ch, "Works on our front desk tablet too.", 28)

      sg =
        c.(
          "segun",
          i_98ue,
          nil,
          "Nobody asked for water reminders. Fix the workout library first.",
          120
        )

      fn1 =
        c.(
          "fitnaija",
          i_98ue,
          sg,
          "Gym owners asked for this. Members forget water and cramp mid-session. It matters to us.",
          90
        )

      c.("tunde", i_98ue, sg, "The library is next after the picker. Both matter.", 80)
      c.("wanjiru", i_98ue, sg, "My clients would disagree, water was their top request.", 75)

      zb =
        c.(
          "zainab",
          i_98ue,
          nil,
          "Our Abuja members would use this at 60 minutes. Can trainers set the interval for a whole class?",
          180
        )

      c.("tunde", i_98ue, zb, "Yes, that's in the plan for trainers on Paystack plans.", 170)

      for {cm, l, d} <- [
            {w1, 24, 0},
            {t1, 9, 0},
            {w2, 3, 0},
            {k1, 5, 0},
            {t2, 7, 0},
            {ch, 11, 1},
            {if1, 8, 0},
            {sg, 3, 14},
            {fn1, 18, 2},
            {zb, 16, 0}
          ],
          do: likes.(cm, l, d)

      c.("tunde", i_x7b2, nil, "This is the best change this month. My thumbs thank you.", 600)
      c.("kemi", i_k3m9, nil, "Thanks Ngozi, bigger tally font is going in this week.", 100)

      c.(
        "ngozi",
        i_q2w9,
        nil,
        "Did you include the Aba delivery promo? It drops the price by about 4%.",
        200
      )

      IO.puts("threads created")

      # ---------------------------------------------------------------- baseline counts (demo only)
      for {i, l, d} <- [
            {i_98ue, 186, 4},
            {i_k3m9, 58, 2},
            {i_x7b2, 94, 1},
            {i_q2w9, 12, 19},
            {i_m4n6, 41, 1},
            {i_5tz8, 73, 0},
            {i_a1s2, 33, 2},
            {i_c0v8, 121, 3}
          ],
          do: likes.(i, l, d)

      for {p, l, d} <- [
            {fitt, 642, 11},
            {payme, 186, 4},
            {shamba, 142, 6},
            {loadshare, 88, 5},
            {threadhaus, 34, 9},
            {clinic, 76, 1},
            {gympass, 21, 0}
          ],
          do: likes.(p, l, d)

      # Real reactions from the demo viewer (Kemi) so her +/- shows as pressed.
      Repo.insert_all(Ooll.Reactions.Reaction, [
        %{
          user_id: u["kemi"].id,
          subject_type: "input",
          subject_id: i_98ue.id,
          value: 1,
          inserted_at: DateTime.utc_now(:second),
          updated_at: DateTime.utc_now(:second)
        },
        %{
          user_id: u["kemi"].id,
          subject_type: "project",
          subject_id: fitt.id,
          value: 1,
          inserted_at: DateTime.utc_now(:second),
          updated_at: DateTime.utc_now(:second)
        },
        %{
          user_id: u["kemi"].id,
          subject_type: "input",
          subject_id: i_q2w9.id,
          value: -1,
          inserted_at: DateTime.utc_now(:second),
          updated_at: DateTime.utc_now(:second)
        }
      ])

      # Recompute hot scores with the baseline counts and real timestamps.
      for i <- Repo.all(Input) do
        Repo.update_all(from(x in Input, where: x.id == ^i.id),
          set: [
            hot:
              Ooll.Ranking.hot(i.likes_count, i.dislikes_count, i.comments_count, i.inserted_at)
          ]
        )
      end

      for p <- Repo.all(Project) do
        Repo.update_all(from(x in Project, where: x.id == ^p.id),
          set: [
            hot:
              Ooll.Ranking.hot(
                p.likes_count,
                p.dislikes_count,
                p.threads_count,
                p.last_input_at || p.inserted_at
              )
          ]
        )
      end

      # Join requests waiting for Tunde
      {:ok, _} =
        Projects.request_to_join(fitt, u["chidi"], %{
          "message" =>
            "I build Flutter apps on low-end Android every day. Happy to own offline audio caching."
        })

      # ---------------------------------------------------------------- genres
      for p <- Repo.all(Project), do: Genres.classify_project(p.id)
      Genres.refresh_counts()
      IO.puts("genres classified")

      # ---------------------------------------------------------------- spaces
      {:ok, nhb} =
        Spaces.create_space(u["tunde"], %{
          "name" => "Naija Health Builders",
          "description" =>
            "Builders in health and fitness across Nigeria, Ghana and Kenya. Show your work, get honest threads.",
          "visibility" => "public"
        })

      nhb =
        nhb
        |> Ecto.Changeset.change(
          verified: true,
          topics: ["Healthtech", "Fitness", "Wearables", "Funding"]
        )
        |> Repo.update!()

      for who <- ~w(fitnaija ifeoma amaka wanjiru kemi kwabena sipho zainab chidi),
          do: Spaces.join(nhb, u[who])

      Repo.update_all(
        from(m in Ooll.Spaces.SpaceMember,
          where: m.space_id == ^nhb.id and m.user_id == ^u["ifeoma"].id
        ),
        set: [role: "moderator"]
      )

      Repo.update_all(
        from(m in Ooll.Spaces.SpaceMember,
          where: m.space_id == ^nhb.id and m.user_id == ^u["fitnaija"].id
        ),
        set: [role: "partner"]
      )

      show = Repo.get_by!(Ooll.Spaces.Channel, space_id: nhb.id, name: "show-your-inputs")

      show
      |> Ecto.Changeset.change(
        pinned:
          "Share one input a day. Paste its ooll.space/… link and the thread stays in one place.",
        topic: "share one input a day, link it with its ID"
      )
      |> Repo.update!()

      for name <- ~w(fittapp-testers funding-intros cofounder-wanted),
          do: Spaces.create_channel(nhb, %{"name" => name})

      show = Repo.get!(Ooll.Spaces.Channel, show.id)

      msgs = [
        {"tunde",
         "Posted Day 14 for FITTapp. Water reminders are live, would love eyes from anyone running a gym. ooll.space/98ueh2xw",
         160},
        {"fitnaija",
         "We'll put it in front of two Abuja branches this week. Members already ask for it.",
         140},
        {"ifeoma",
         "Design note: the interval picker should reuse the rep counter's big tap target.", 110},
        {"amaka",
         "Shared mine from ClinicQueue. Queue tickets by USSD, no smartphone needed. ooll.space/7hj3k9lz",
         70}
      ]

      for {who, body, mins} <- msgs do
        {:ok, m} = Spaces.post_message(nhb, show, u[who], body)
        t = DemoSeed.ago(m: mins)

        Repo.update_all(from(x in Ooll.Spaces.Message, where: x.id == ^m.id),
          set: [inserted_at: t, updated_at: t]
        )
      end

      {:ok, lmd} =
        Spaces.create_space(u["chidi"], %{
          "name" => "Lagos Mobile Devs",
          "description" => "Android, iOS and Flutter devs in Lagos. Weekly show-and-tell.",
          "visibility" => "public"
        })

      for who <- ~w(tunde kemi kwabena ifeoma), do: Spaces.join(lmd, u[who])

      {:ok, harth} =
        Spaces.create_space(u["bayode"], %{
          "name" => "Harth Studio",
          "description" => "Our team room.",
          "visibility" => "private",
          "kind" => "team"
        })

      for who <- ~w(kemi blessing),
          do:
            Repo.insert!(%Ooll.Spaces.SpaceMember{
              space_id: harth.id,
              user_id: u[who].id,
              status: "active"
            })

      {:ok, eaa} =
        Spaces.create_space(u["mwangi"], %{
          "name" => "East Africa Agritech",
          "description" => "Farmers, aggregators and builders across Kenya, Uganda and Tanzania.",
          "visibility" => "public"
        })

      for who <- ~w(wanjiru kemi), do: Spaces.join(eaa, u[who])

      IO.puts("spaces created")

      # ---------------------------------------------------------------- DMs (Kemi is the demo viewer)
      {:ok, conv} = Messages.get_or_create_conversation(u["kemi"], u["tunde"])

      dms = [
        {"tunde",
         "Saw your PayMe Small input from the Surulere test. The offline receipts idea is exactly what our gym trainers need for cash sales.",
         40},
        {"kemi",
         "Thanks! A trainer on Paystack plus offline receipts could be a good fit. Here's the thread where the shop owner's feedback came in. ooll.space/k3m9p0qa",
         38},
        {"tunde", "Nice. Here's today's FITTapp input, in case it helps. ooll.space/98ueh2xw",
         35},
        {"kemi",
         "Read the thread, the interval picker idea from Wanjiru is smart. Want me to join as a contributor on payments?",
         30},
        {"tunde", "Yes please. Send a request to join so it's on record.", 25}
      ]

      for {who, body, mins} <- dms do
        {:ok, m} = Messages.send_message(conv, u[who], body)
        t = DemoSeed.ago(m: mins)

        Repo.update_all(from(x in Ooll.Messages.DirectMessage, where: x.id == ^m.id),
          set: [inserted_at: t]
        )
      end

      Messages.mark_read(conv, u["kemi"])

      for {who, body} <- [
            {"wale", "Happy to intro you to a POS distributor in Lagos."},
            {"ifeoma", "Design note on the interval picker, have a look when you can."}
          ] do
        {:ok, cv} = Messages.get_or_create_conversation(u[who], u["kemi"])
        Messages.send_message(cv, u[who], body)
      end

      # ---------------------------------------------------------------- team
      {:ok, org} =
        Orgs.create_org(u["bayode"], %{
          "name" => "Harth Studio",
          "slug" => "harth-studio",
          "kind" => "team",
          "description" =>
            "What the team shipped. A quiet place for Bayode to see the work before anyone knocks."
        })

      for {who, title} <- [
            {"kemi", "engineer"},
            {"blessing", "design"},
            {"kwabena", "backend"},
            {"ngozi", "research"}
          ],
          do: Orgs.add_member(org, u[who], "member", title)

      # ---------------------------------------------------------------- affinity: what Kemi visits
      for {pid, n} <- [{fitt.id, 9}, {payme.id, 6}, {shamba.id, 3}],
          _ <- 1..n,
          do: Feeds.bump_project(u["kemi"].id, pid, :view)

      IO.puts("""

      Demo data ready. Log in as any demo user, e.g.
        kemi@demo.ooll.space / #{password}   (the viewer in the mockups)
        tunde@demo.ooll.space / #{password}  (FITTapp owner)
      """)
    end,
    timeout: :infinity
  )
end
