# -----------------
# 1. IMPORT MODULES
# -----------------
import streamlit as st
import pandas as pd
from snowflake.snowpark.context import get_active_session

session = get_active_session()

st.set_page_config(page_title="Netflix Analytics", page_icon="🎬", layout="wide")

# -----------------------------------------
# 2. YOUR DETAILS (edit these)
# -----------------------------------------
MY_NAME = "Amal AK"
MY_ROLE = "Data Engineer / Student"
MY_BATCH = "BATCH106"
MY_EMAIL = "amalak1082000@gmail.com"
MY_LINKEDIN = "https://www.linkedin.com/in/your-profile"

DB = "NETFLIX_ANALYTICS_DB.RAW"


# -----------------------------------------
# 3. LOAD DATA (tables created by your SQL)
# -----------------------------------------
@st.cache_data(show_spinner="Loading data from Snowflake...")
def load(table):
    out = session.sql(f"SELECT * FROM {DB}.{table}").to_pandas()
    out.columns = [c.lower() for c in out.columns]
    return out


clean = load("NETFLIX_CLEAN")
genre = load("NETFLIX_GENRE")
country_df = load("NETFLIX_COUNTRY")
actor = load("NETFLIX_ACTOR")
director = load("NETFLIX_DIRECTOR")

# -----------------------------------------
# 4. SIDEBAR: ABOUT ME + FILTERS
# -----------------------------------------
with st.sidebar:
    st.header("👤 About Me")
    st.write(f"**Name:** {MY_NAME}")
    st.write(f"**Role:** {MY_ROLE}")
    st.write(f"**Batch:** {MY_BATCH}")
    st.write(f"**Email:** {MY_EMAIL}")
    st.markdown(f"[LinkedIn]({MY_LINKEDIN})")
    st.divider()

    st.header("🔎 Filters")
    types = st.multiselect("Content type", sorted(clean["content_type"].unique()))
    groups = st.multiselect("Audience group", sorted(clean["rating_group"].unique()))
    countries = st.multiselect(
        "Country", sorted(country_df["country"].dropna().unique())
    )

years = pd.to_numeric(clean["year_added"], errors="coerce").dropna().astype(int)

if years.empty:
    year_range = None
    st.info("No year data available.")
else:
    y_min, y_max = int(years.min()), int(years.max())
    if y_min < y_max:
        year_range = st.slider("Year added", y_min, y_max, (y_min, y_max))
    else:
        year_range = (y_min, y_max)
        st.caption(f"Only year available: {y_min}")
        
f = clean.copy()
if year_range:
    f = f[(f["year_added"].isna()) | f["year_added"].between(*year_range)]

for col in ["year_added", "month_added", "release_year", "years_to_netflix", "duration_value"]:
    clean[col] = pd.to_numeric(clean[col], errors="coerce")
    
if years.empty:
    year_range = None
    st.info("No year data available.")
else:
    y_min, y_max = int(years.min()), int(years.max())
    if y_min < y_max:
        year_range = st.slider("Year added", y_min, y_max, (y_min, y_max))
    else:
        year_range = (y_min, y_max)
        st.caption(f"Only year available: {y_min}")

# Apply filters to the main table
f = clean.copy()
f = f[(f["year_added"].isna()) | f["year_added"].between(*year_range)]
if types:
    f = f[f["content_type"].isin(types)]
if groups:
    f = f[f["rating_group"].isin(groups)]
if countries:
    ids = country_df.loc[country_df["country"].isin(countries), "show_id"]
    f = f[f["show_id"].isin(ids)]

# Keep the bridge tables in sync with the filters
ids = set(f["show_id"])
g = genre[genre["show_id"].isin(ids)]
c = country_df[country_df["show_id"].isin(ids)]
a = actor[actor["show_id"].isin(ids)]
d = director[director["show_id"].isin(ids)]

# -----------------------------------------
# 5. HEADER + KPIs
# -----------------------------------------
st.title("🎬 Netflix Content Analytics")
st.caption(f"Built by {MY_NAME} | {MY_BATCH}")

if f.empty:
    st.warning("No titles match these filters. Try widening them.")
    st.stop()

total = len(f)
movies = (f["content_type"] == "Movie").sum()
shows = (f["content_type"] == "Tv Show").sum()
movie_len = f.loc[f["duration_unit"] == "Minutes", "duration_value"].mean()
seasons = f.loc[f["duration_unit"] == "Seasons", "duration_value"].mean()

k1, k2, k3, k4, k5 = st.columns(5)
k1.metric("Total Titles", f"{total:,}")
k2.metric("Movies", f"{movies:,}", f"{100 * movies / total:.1f}%", delta_color="off")
k3.metric("TV Shows", f"{shows:,}", f"{100 * shows / total:.1f}%", delta_color="off")
k4.metric("Countries", c["country"].nunique())
k5.metric("Genres", g["genre"].nunique())

k6, k7, k8, k9, k10 = st.columns(5)
k6.metric("Directors", d["director"].nunique())
k7.metric("Avg Years Release → Netflix", round(f["years_to_netflix"].mean(), 1))
k8.metric("Avg Movie Length (min)", "-" if pd.isna(movie_len) else round(movie_len))
k9.metric("Avg TV Seasons", "-" if pd.isna(seasons) else round(seasons, 1))
k10.metric("Adult Content %", f"{100 * (f['rating_group'] == 'Adults').mean():.1f}%")

st.divider()

# -----------------------------------------
# 6. INSIGHTS (tabs)
# -----------------------------------------
t1, t2, t3, t4, t5, t6 = st.tabs(
    ["📈 Growth", "🌍 Countries & Genres", "👥 Audience", "🎭 People", "⏱ Duration", "🗃 Data"]
)

# ---- Growth
with t1:
    l, r = st.columns(2)
    with l:
        st.subheader("Titles added per year")
        yearly = (
            f.dropna(subset=["year_added"])
            .groupby(["year_added", "content_type"])
            .size()
            .unstack(fill_value=0)
        )
        yearly.index = yearly.index.astype(int)
        st.line_chart(yearly)
    with r:
        st.subheader("Titles added by month")
        monthly = (
            f.dropna(subset=["month_added"])
            .groupby(["month_added", "month_name"])
            .size()
            .reset_index(name="titles")
            .sort_values("month_added")
            .set_index("month_name")["titles"]
        )
        st.bar_chart(monthly)

    l, r = st.columns(2)
    with l:
        st.subheader("Catalogue freshness")
        yt = f["years_to_netflix"].dropna()
        bins = pd.cut(
            yt,
            bins=[-100, 1, 5, 10, 200],
            labels=[
                "Within 1 yr of release",
                "2-5 yrs after release",
                "6-10 yrs after release",
                "10+ yrs after release",
            ],
        )
        fresh = bins.value_counts().reindex(bins.cat.categories)
        st.bar_chart(fresh)
    with r:
        st.subheader("Release decade mix")
        decade = (f["release_year"] // 10 * 10).astype(int).value_counts().sort_index()
        st.bar_chart(decade)

# ---- Countries & Genres
with t2:
    l, r = st.columns(2)
    with l:
        st.subheader("Top 10 countries")
        topc = c["country"].value_counts().head(10)
        st.bar_chart(topc)
    with r:
        st.subheader("Top 10 genres")
        topg = g["genre"].value_counts().head(10)
        st.bar_chart(topg)

    l, r = st.columns(2)
    with l:
        st.subheader("Top 5 countries: movies vs TV shows")
        top5 = c["country"].value_counts().head(5).index
        mix = (
            c[c["country"].isin(top5)]
            .groupby(["country", "content_type"])
            .size()
            .unstack(fill_value=0)
        )
        st.bar_chart(mix)
    with r:
        st.subheader("Top 5 genres by content type")
        gt = (
            g.groupby(["content_type", "genre"])
            .size()
            .reset_index(name="titles")
            .sort_values(["content_type", "titles"], ascending=[True, False])
            .groupby("content_type")
            .head(5)
        )
        st.dataframe(gt, use_container_width=True, hide_index=True)

# ---- Audience
with t3:
    l, r = st.columns(2)
    with l:
        st.subheader("Ratings")
        st.bar_chart(f["rating"].value_counts())
    with r:
        st.subheader("Audience group by content type")
        aud = f.groupby(["rating_group", "content_type"]).size().unstack(fill_value=0)
        st.bar_chart(aud)

    st.subheader("Countries leaning toward mature content (min 5 titles)")
    mature = (
        f[f["primary_country"] != "Unknown"]
        .groupby("primary_country")
        .agg(titles=("show_id", "count"), pct_adult=("rating_group", lambda s: round(100 * (s == "Adults").mean(), 1)))
        .query("titles >= 5")
        .sort_values("pct_adult", ascending=False)
        .head(10)
    )
    st.dataframe(mature, use_container_width=True)

# ---- People
with t4:
    l, r = st.columns(2)
    with l:
        st.subheader("Top 10 directors")
        st.bar_chart(d["director"].value_counts().head(10))
    with r:
        st.subheader("Top 10 actors")
        st.bar_chart(a["actor"].value_counts().head(10))

# ---- Duration
with t5:
    l, r = st.columns(2)
    with l:
        st.subheader("Movie length distribution")
        mv = f[(f["content_type"] == "Movie") & (f["duration_unit"] == "Minutes")]["duration_value"].dropna()
        if mv.empty:
            st.info("No movies in the current selection.")
        else:
            buckets = pd.cut(
                mv,
                bins=[0, 60, 90, 120, 150, 1000],
                right=False,
                labels=["Under 60", "60-89", "90-119", "120-149", "150+"],
            ).value_counts().sort_index()
            st.bar_chart(buckets)
    with r:
        st.subheader("TV shows by number of seasons")
        tv = f[(f["content_type"] == "Tv Show") & (f["duration_unit"] == "Seasons")]["duration_value"].dropna().astype(int)
        if tv.empty:
            st.info("No TV shows in the current selection.")
        else:
            st.bar_chart(tv.value_counts().sort_index())

# ---- Data
with t6:
    st.subheader("Cleaned data")
    st.dataframe(
        f.drop(columns=["description"], errors="ignore"),
        use_container_width=True,
        hide_index=True,
    )
    st.download_button(
        "Download filtered data (CSV)",
        f.to_csv(index=False).encode("utf-8"),
        file_name="netflix_filtered.csv",
        mime="text/csv",
    )