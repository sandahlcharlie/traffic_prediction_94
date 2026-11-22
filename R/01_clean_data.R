# ==========================================================
# STAT 411 Course Project - I-94 Westbound Daily Traffic
# 01_clean_data.R : read, clean, and merge traffic + weather,
#                   build calendar / holiday predictors
# Run from the repository root.
# Output: data/processed/daily_2022_2024.csv
#         data/processed/calendar_2025.csv
# ==========================================================

library(readxl)
library(dplyr)
library(lubridate)
library(timeDate)

# ---------- Traffic ----------
traffic <- read.csv("data/raw/WB_Traffic_2022_2024.csv",
                    na.strings = "NA") |>
  mutate(date = as.Date(date))

stopifnot(all(diff(traffic$date) == 1))        # complete daily sequence
cat("Traffic rows:", nrow(traffic),
    " missing:", sum(is.na(traffic$traffic_volume)), "\n")
print(table(year(traffic$date[is.na(traffic$traffic_volume)])))

# ---------- Weather (MSP airport, 2020-2024) ----------
# Codes: T = trace (set to 0 here, flagged separately), M = missing (none present)
wx_raw <- read_excel("data/raw/weather_msp_2020_2024.xlsx",
                     skip = 1, col_types = "text")
names(wx_raw) <- c("date", "tmax", "tmin", "precip", "snow", "snow_depth")

to_num <- function(x) as.numeric(ifelse(x == "T", "0", ifelse(x == "M", NA, x)))

weather <- wx_raw |>
  mutate(date        = as.Date(as.numeric(date), origin = "1899-12-30"),
         precip_trace = as.integer(precip == "T"),
         snow_trace   = as.integer(snow == "T"),
         across(c(tmax, tmin, precip, snow, snow_depth), to_num))

stopifnot(all(diff(weather$date) == 1), !anyNA(weather))
cat("Weather range:", format(range(weather$date)), "\n")

# ---------- Holidays / calendar ----------
# Observed federal holidays (weekend holidays shift to Fri/Mon), plus
# days around Thanksgiving and Christmas that show reduced traffic.
make_calendar <- function(dates) {
  yrs <- unique(year(dates))
  hol <- function(f) as.Date(f(yrs))
  observed <- function(d) {               # Sat -> Fri, Sun -> Mon
    wd <- wday(d, week_start = 1)
    d + ifelse(wd == 6, -1, ifelse(wd == 7, 1, 0))
  }
  newyear   <- observed(hol(USNewYearsDay))
  mlk       <- hol(USMLKingsBirthday)
  presidents<- hol(USPresidentsDay)
  memorial  <- hol(USMemorialDay)
  juneteenth<- observed(hol(USJuneteenthNationalIndependenceDay))
  july4     <- observed(hol(USIndependenceDay))
  labor     <- hol(USLaborDay)
  thanks    <- hol(USThanksgivingDay)
  xmas      <- observed(hol(USChristmasDay))

  tibble(date = dates) |>
    mutate(
      year   = year(date),
      month  = month(date),
      doy    = yday(date),
      dow    = wday(date, label = TRUE, week_start = 1),
      weekend = as.integer(dow %in% c("Sat", "Sun")),
      t      = as.numeric(date - as.Date("2022-01-01")) + 1,  # trend index
      h_newyear    = as.integer(date %in% newyear | format(date, "%m-%d") == "01-01"),
      h_mlk        = as.integer(date %in% mlk),
      h_presidents = as.integer(date %in% presidents),
      h_memorial   = as.integer(date %in% memorial),
      h_juneteenth = as.integer(date %in% juneteenth),
      h_july4      = as.integer(date %in% july4 | format(date, "%m-%d") == "07-04"),
      h_labor      = as.integer(date %in% labor),
      h_thanks     = as.integer(date %in% thanks),
      h_thanks_fri = as.integer(date %in% (thanks + 1)),
      h_thanks_wknd= as.integer(date %in% c(thanks + 2, thanks + 3)),
      h_xmas_eve   = as.integer(format(date, "%m-%d") == "12-24"),
      h_xmas       = as.integer(date %in% xmas | format(date, "%m-%d") == "12-25"),
      # week between Christmas and New Year (lighter commuting)
      h_xmas_week  = as.integer(format(date, "%m-%d") >= "12-26" &
                                format(date, "%m-%d") <= "12-31" &
                                !(date %in% xmas)),
      h_nye        = as.integer(format(date, "%m-%d") == "12-31")
    )
}

daily <- make_calendar(traffic$date) |>
  left_join(traffic, by = "date") |>
  left_join(weather, by = "date") |>
  mutate(log_traffic = log(traffic_volume))

cal_2025 <- make_calendar(seq(as.Date("2025-01-01"), as.Date("2025-12-31"), by = "day"))
stopifnot(nrow(cal_2025) == 365)

# Day-of-year weather climatology from 2020-2024 (candidate way to supply
# "future" weather for 2025: only uses information available by 2024-12-31)
wx_clim <- weather |>
  mutate(doy = pmin(yday(date), 365)) |>
  group_by(doy) |>
  summarise(tmax_clim   = mean(tmax), tmin_clim = mean(tmin),
            precip_clim = mean(precip), snow_clim = mean(snow),
            p_snow_1in  = mean(snow >= 1),   # probability of >= 1 inch snow
            .groups = "drop")

dir.create("data/processed", showWarnings = FALSE, recursive = TRUE)
write.csv(daily,    "data/processed/daily_2022_2024.csv", row.names = FALSE)
write.csv(cal_2025, "data/processed/calendar_2025.csv",   row.names = FALSE)
write.csv(wx_clim,  "data/processed/weather_climatology_doy.csv", row.names = FALSE)

cat("Missing traffic dates:\n")
print(daily |> filter(is.na(traffic_volume)) |> select(date, dow))
