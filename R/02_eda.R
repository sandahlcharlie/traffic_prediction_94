# ==========================================================
# STAT 411 Course Project - I-94 Westbound Daily Traffic
# 02_eda.R : exploratory analysis (patterns over time, weekly
#            and annual seasonality, holidays, weather)
# Run from the repository root after 01_clean_data.R.
# Output: figures/eda_*.png, output/eda_*.csv
# ==========================================================

library(dplyr)
library(ggplot2)
library(forecast)

daily <- read.csv("data/processed/daily_2022_2024.csv") |>
  mutate(date = as.Date(date),
         dow  = factor(dow, levels = c("Mon","Tue","Wed","Thu","Fri","Sat","Sun")))

dir.create("figures", showWarnings = FALSE)
dir.create("output",  showWarnings = FALSE)
save_fig <- function(p, name, w = 9, h = 4.5)
  ggsave(file.path("figures", paste0(name, ".png")), p, width = w, height = h, dpi = 150)
theme_set(theme_minimal(base_size = 11))

hol_cols <- grep("^h_", names(daily), value = TRUE)
daily$any_holiday <- as.integer(rowSums(daily[hol_cols]) > 0)

# ---------- 1. Series over time ----------
p1 <- ggplot(daily, aes(date, traffic_volume)) +
  geom_line(colour = "grey40", linewidth = 0.3) +
  geom_smooth(method = "loess", span = 0.15, se = FALSE, colour = "steelblue") +
  geom_rug(data = filter(daily, is.na(traffic_volume)), aes(x = date),
           inherit.aes = FALSE, colour = "red", sides = "b") +
  labs(title = "Daily westbound I-94 traffic, 2022-2024",
       subtitle = "Blue = loess trend; red ticks = missing days",
       x = NULL, y = "Vehicles per day")
save_fig(p1, "eda_01_series")

# ---------- 2. Day-of-week pattern ----------
p2 <- daily |> filter(any_holiday == 0) |>
  ggplot(aes(dow, traffic_volume)) +
  geom_boxplot(fill = "grey85", outlier.size = 0.8) +
  facet_wrap(~year) +
  labs(title = "Traffic by day of week (non-holidays)", x = NULL, y = "Vehicles per day")
save_fig(p2, "eda_02_dow")

dow_tab <- daily |> filter(any_holiday == 0) |>
  group_by(dow) |>
  summarise(mean = mean(traffic_volume, na.rm = TRUE),
            sd   = sd(traffic_volume, na.rm = TRUE), .groups = "drop")
print(dow_tab)
write.csv(dow_tab, "output/eda_dow_means.csv", row.names = FALSE)

# ---------- 3. Annual seasonality & growth ----------
month_tab <- daily |> filter(any_holiday == 0, weekend == 0) |>
  group_by(year, month) |>
  summarise(mean_weekday = mean(traffic_volume, na.rm = TRUE), .groups = "drop")
p3 <- ggplot(month_tab, aes(month, mean_weekday, colour = factor(year))) +
  geom_line() + geom_point() +
  scale_x_continuous(breaks = 1:12, labels = month.abb) +
  labs(title = "Mean non-holiday weekday traffic by month",
       x = NULL, y = "Vehicles per day", colour = "Year")
save_fig(p3, "eda_03_monthly")

year_tab <- daily |> group_by(year) |>
  summarise(mean = mean(traffic_volume, na.rm = TRUE),
            n_missing = sum(is.na(traffic_volume)), .groups = "drop") |>
  mutate(pct_change = 100 * (mean / lag(mean) - 1))
print(year_tab)
write.csv(year_tab, "output/eda_year_means.csv", row.names = FALSE)

# ---------- 4. Holiday effects ----------
# Ratio of holiday traffic to the median of same weekday, same month/year, non-holidays
base <- daily |> filter(any_holiday == 0) |>
  group_by(year, month, dow) |>
  summarise(base = median(traffic_volume, na.rm = TRUE), .groups = "drop")
hol_tab <- lapply(hol_cols, function(h) {
  daily |> filter(.data[[h]] == 1) |>
    left_join(base, by = c("year", "month", "dow")) |>
    summarise(holiday = h, n = sum(!is.na(traffic_volume)),
              mean_ratio = mean(traffic_volume / base, na.rm = TRUE))
}) |> bind_rows() |> arrange(mean_ratio)
print(hol_tab)
write.csv(hol_tab, "output/eda_holiday_ratios.csv", row.names = FALSE)

p4 <- ggplot(hol_tab, aes(reorder(holiday, mean_ratio), mean_ratio)) +
  geom_col(fill = "steelblue") + geom_hline(yintercept = 1, linetype = 2) +
  coord_flip() +
  labs(title = "Holiday traffic relative to a typical same-weekday day",
       x = NULL, y = "Ratio (1 = normal)")
save_fig(p4, "eda_04_holidays", w = 7, h = 5)

# ---------- 5. Weather relationships ----------
# Remove calendar effects first, then look at what is left vs weather.
cal_fit <- lm(log_traffic ~ dow + factor(month) + factor(year) +
                h_newyear + h_mlk + h_presidents + h_memorial + h_juneteenth +
                h_july4 + h_labor + h_thanks + h_thanks_fri + h_thanks_wknd +
                h_xmas_eve + h_xmas + h_xmas_week + h_nye,
              data = daily, na.action = na.exclude)
daily$cal_resid <- residuals(cal_fit)
cat("\nCalendar-only regression R^2:", round(summary(cal_fit)$r.squared, 3), "\n")

wx_long <- bind_rows(
  daily |> transmute(cal_resid, var = "Snowfall (in)",       value = snow),
  daily |> transmute(cal_resid, var = "Precipitation (in)",  value = precip),
  daily |> transmute(cal_resid, var = "Min temperature (F)", value = tmin),
  daily |> transmute(cal_resid, var = "Snow depth (in)",     value = snow_depth))
p5 <- ggplot(wx_long, aes(value, cal_resid)) +
  geom_point(alpha = 0.25, size = 0.8) +
  geom_smooth(method = "loess", se = FALSE, colour = "firebrick") +
  facet_wrap(~var, scales = "free_x") +
  labs(title = "Calendar-adjusted log traffic vs weather",
       subtitle = "Residuals from log(traffic) ~ weekday + month + year + holidays",
       x = NULL, y = "Residual (log scale)")
save_fig(p5, "eda_05_weather", w = 9, h = 6)

wx_fit <- lm(cal_resid ~ snow + I(snow^2) + precip + tmin + snow_depth, data = daily)
print(summary(wx_fit))

# Biggest unexplained drops -- check which are weather
cat("\nLargest negative calendar residuals:\n")
print(daily |> arrange(cal_resid) |>
        select(date, dow, traffic_volume, cal_resid, snow, precip, tmin) |> head(15))

# ---------- 6. Autocorrelation ----------
y_ts <- ts(daily$log_traffic, frequency = 7)
png("figures/eda_06_acf_log_traffic.png", width = 1350, height = 600, res = 150)
par(mfrow = c(1, 2))
Acf(y_ts, lag.max = 60, na.action = na.pass, main = "ACF: log traffic")
Pacf(y_ts, lag.max = 60, na.action = na.pass, main = "PACF: log traffic")
dev.off()

png("figures/eda_07_acf_cal_resid.png", width = 1350, height = 600, res = 150)
par(mfrow = c(1, 2))
Acf(daily$cal_resid, lag.max = 60, na.action = na.pass, main = "ACF: calendar-model residuals")
Pacf(daily$cal_resid, lag.max = 60, na.action = na.pass, main = "PACF: calendar-model residuals")
dev.off()
