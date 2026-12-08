defmodule Ooll.Genres.Taxonomy do
  @moduledoc """
  The seeded genre taxonomy. Keywords drive the built-in classifier; edit and
  redeploy to tune it (upserted on boot and by migration).
  """

  @genres [
    {"fintech", "Fintech", "green", "Payments, banking, savings, credit and money tools",
     ~w(fintech payment payments pay wallet wallets bank banking loan loans lending credit savings ajo esusu thrift susu remittance remittances paystack flutterwave pos transfer transfers invoice invoices insurance insurtech crypto naira cedi mpesa m-pesa ussd budgeting fx kyc merchant merchants cashflow)},
    {"agritech", "Agritech", "olive", "Farming, food supply and rural markets",
     ~w(farm farms farmer farmers farming agric agriculture crop crops harvest produce cassava maize cocoa poultry livestock irrigation seed seeds fertilizer agritech grower growers yield cooperative cooperatives)},
    {"healthtech", "Healthtech", "terra", "Clinics, patients, pharmacies and care",
     ~w(health clinic clinics hospital hospitals patient patients doctor doctors nurse nurses pharmacy pharmacies drug drugs medical medicine telemedicine diagnosis maternal malaria healthcare hydration)},
    {"edtech", "Edtech", "ochre", "Learning, schools, exams and skills",
     ~w(school schools student students learn learning teacher teachers course courses education exam exams waec jamb tutor tutoring classroom edtech literacy bootcamp curriculum)},
    {"logistics", "Logistics", "terra", "Delivery, freight, fleets and movement",
     ~w(logistics delivery deliveries dispatch rider riders truck trucks freight shipping courier fleet route routes warehouse last-mile haulage parcel parcels carriers carrier corridor)},
    {"commerce", "Commerce", "ochre", "Selling, marketplaces, retail and trade",
     ~w(shop shops store stores marketplace marketplaces ecommerce e-commerce sell selling seller sellers buyer buyers retail wholesale catalogue catalog market markets trader traders checkout inventory supplier suppliers)},
    {"creative", "Creative & media", "plum", "Music, film, content and design",
     ~w(music artist artists film films video videos podcast podcasts content creator creators media design art photography writing comics animation nollywood afrobeats gallery)},
    {"fashion", "Fashion", "plum", "Clothing, textiles, beauty and style",
     ~w(fashion clothing clothes ankara tailor tailors textile textiles fabric fabrics style wear apparel shoes beauty aso-oke kente)},
    {"energy", "Energy", "olive", "Solar, power and electricity access",
     ~w(solar energy power electricity grid battery batteries inverter inverters generator generators diesel off-grid mini-grid meter meters)},
    {"climate", "Climate", "olive", "Climate, waste, recycling and sustainability",
     ~w(climate carbon emissions recycling recycle waste plastic plastics sustainability sustainable environment flood floods trees empty-miles)},
    {"govtech", "Govtech & civic", "teal", "Government, civic tech and public services",
     ~w(government civic citizens citizen election elections vote voting public policy budget transparency tax taxes permit permits nin council)},
    {"ai", "AI", "teal", "Machine learning, LLMs and automation",
     ~w(ai ml machine-learning model models llm llms gpt neural nlp vision chatbot chatbots dataset datasets inference prediction automation)},
    {"devtools", "Devtools", "teal", "Tools, APIs and infrastructure for builders",
     ~w(api apis sdk sdks developer developers cli library libraries framework open-source github code coding devops database deploy hosting elixir typescript)},
    {"mobile", "Mobile", "teal", "Apps for phones, offline-first and USSD/SMS",
     ~w(app apps android ios mobile smartphone smartphones flutter react-native offline pwa sms whatsapp)},
    {"fitness", "Fitness", "green", "Gyms, workouts, sport and wellness",
     ~w(fitness gym gyms workout workouts exercise training trainer trainers rep reps running wellness steps sport sports)},
    {"realestate", "Real estate", "ochre", "Housing, rentals, land and property",
     ~w(rent renting rental rentals landlord landlords tenant tenants property properties housing apartment apartments estate land mortgage shortlet)},
    {"food", "Food", "terra", "Restaurants, recipes, kitchens and catering",
     ~w(food foods restaurant restaurants recipe recipes kitchen kitchens chef chefs meal meals cook cooking jollof catering snacks bakery)},
    {"business", "Business & services", "ochre", "SMEs, services, B2B and operations",
     ~w(business businesses smes sme services consulting agency b2b startup startups hr hiring recruitment accounting bookkeeping sales crm)},
    {"social", "Social impact", "green", "Inclusion, communities and non-profits",
     ~w(community communities nonprofit ngo ngos charity inclusion women youth girls accessibility disability poverty volunteer volunteers impact underserved)},
    {"other", "Other", "green", "Ideas that don't fit a box (yet)", []}
  ]

  def all, do: @genres

  def rows do
    @genres
    |> Enum.with_index()
    |> Enum.map(fn {{slug, name, color, desc, kw}, i} ->
      %{slug: slug, name: name, color: color, description: desc, keywords: kw, position: i}
    end)
  end

  @doc "Idempotently insert/refresh the taxonomy."
  def upsert_all(repo \\ Ooll.Repo) do
    repo.insert_all("genres", rows(),
      on_conflict: {:replace, [:name, :color, :description, :keywords, :position]},
      conflict_target: [:slug]
    )
  end
end
