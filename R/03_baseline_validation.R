# ==========================================================
# STAT 411 Course Project - I-94 Westbound Daily Traffic
# 03_baseline_validation.R : PRELIMINARY validation setup
#   Train: 2022-01-01 .. 2023-12-31   Validate: 2024 (366 days)
#   This mirrors the real task (a full-year horizon from Dec 31).
#   Compares seasonal naive benchmarks with first-pass
#   regression-with-ARIMA-errors models on log(traffic).
# Run from the repository root after 01_clean_data.R.
# Output: output/validation_accuracy.csv, figures/val_*.png
# ==========================================================

library(dplyr)
library(ggplot2)
library(forecast)

daily <- read.csv("data/processed/daily_2022_2024.csv") |>
  mutate(date = as.Date(date),
         dow  = factor(dow, levels = c("Mon","Tue","Wed","Thu","Fri","Sat","Sun")))

origin <- as.Date("2023-12-31")
train  <- filter(daily, date <= origin)
valid  <- filter(daily, date >  origin)

acc <- function(actual, fc) {
  ok <- !is.na(actual)
  c(RMSE = sqrt(mean((actual[ok] - fc[ok])^2)),
    MAPE = 100 * mean(abs((actual[ok] - fc[ok]) / actual[ok])))
}

# ---------- Benchmarks ----------
# (a) Weekly seasonal naive: repeat the last observed week before the origin.
last_week <- tail(train$traffic_volume, 7)
stopifnot(!anyNA(last_week))
sn7 <- rep(last_week, length.out = nrow(valid))

# (b) Annual seasonal naive aligned on weekday: value 364 days earlier
#     (same weekday last year). If that day is missing, use 371 then 357 days.
lookup <- setNames(daily$traffic_volume, as.character(daily$date))
lag_val <- function(d, k) unname(lookup[as.character(d - k)])
sn364 <- lag_val(valid$date, 364)
sn364 <- ifelse(is.na(sn364), lag_val(valid$date, 371), sn364)
sn364 <- ifelse(is.na(sn364), lag_val(valid$date, 357), sn364)
stopifnot(!anyNA(sn364))

# ---------- Regression predictors ----------
hol_cols <- c("h_newyear","h_mlk","h_presidents","h_memorial","h_juneteenth",
              "h_july4","h_labor","h_thanks","h_thanks_fri","h_xmas_eve",
              "h_xmas","h_xmas_week","h_nye")

fourier_terms <- function(t, K, period = 365.25) {
  out <- sapply(1:K, function(k) cbind(sin(2*pi*k*t/period), cos(2*pi*k*t/period)))
  out <- matrix(out, ncol = 2*K)
  colnames(out) <- paste0(rep(c("S","C"), K), rep(1:K, each = 2), "_365")
  out
}

make_X <- function(d, K = 4, trend = TRUE, weather = NULL) {
  X <- cbind(model.matrix(~ dow, data = d)[, -1],          # Tue..Sun vs Mon
             fourier_terms(d$t, K),
             as.matrix(d[, hol_cols]))
  if (trend) X <- cbind(X, trend = d$t / 365.25)            # per-year slope
  if (!is.null(weather)) X <- cbind(X, as.matrix(weather))
  X
}

# Weather for the validation year must come from information before the
# origin: use 2020-2023 day-of-year climatology (expected snowfall etc.).
wx_raw <- readxl::read_excel("data/raw/weather_msp_2020_2024.xlsx",
                             skip = 1, col_types = "text")
names(wx_raw) <- c("date","tmax","tmin","precip","snow","snow_depth")
wx <- wx_raw |>
  mutate(date = as.Date(as.numeric(date), origin = "1899-12-30"),
         across(-date, ~ as.numeric(ifelse(.x == "T", "0", .x))))
clim <- wx |> filter(date <= origin) |>
  mutate(doy = pmin(as.integer(format(date, "%j")), 365)) |>
  group_by(doy) |>
  summarise(snow = mean(snow), tmin = mean(tmin), .groups = "drop")
valid_wx <- valid |> mutate(doy = pmin(doy, 365)) |>
  select(doy) |> left_join(clim, by = "doy") |> select(snow, tmin)
train_wx <- train |> select(snow, tmin)

y_train <- ts(train$log_traffic, frequency = 7)   # NAs handled by Kalman filter

fit_and_fc <- function(Xtr, Xva, label) {
  fit <- auto.arima(y_train, xreg = Xtr, seasonal = FALSE,
                    stepwise = TRUE, approximation = FALSE)
  fc  <- forecast(fit, xreg = Xva, level = 95)
  cat("\n=====", label, "=====\n"); print(fit)
  list(fit = fit, fc = exp(as.numeric(fc$mean)),
       lo = exp(as.numeric(fc$lower)), hi = exp(as.numeric(fc$upper)))
}

m1 <- fit_and_fc(make_X(train), make_X(valid),
                 "M1: dow + Fourier(K=4) + holidays + trend, ARIMA errors")
m2 <- fit_and_fc(make_X(train, trend = FALSE), make_X(valid, trend = FALSE),
                 "M2: M1 without trend")
m3 <- fit_and_fc(make_X(train, weather = train_wx), make_X(valid, weather = valid_wx),
                 "M3: M1 + snowfall & min temp (climatology for validation)")

# ---------- Accuracy ----------
res <- rbind(
  "Seasonal naive (weekly, lag 7)"   = acc(valid$traffic_volume, sn7),
  "Seasonal naive (annual, lag 364)" = acc(valid$traffic_volume, sn364),
  "M1 reg + ARIMA errors, trend"     = acc(valid$traffic_volume, m1$fc),
  "M2 reg + ARIMA errors, no trend"  = acc(valid$traffic_volume, m2$fc),
  "M3 M1 + weather climatology"      = acc(valid$traffic_volume, m3$fc))
res <- data.frame(model = rownames(res), round(res, 2), row.names = NULL)
cat("\nValidation accuracy (2024, n =", sum(!is.na(valid$traffic_volume)), "days)\n")
print(res)
write.csv(res, "output/validation_accuracy.csv", row.names = FALSE)

# Residual diagnostics (training residuals).
# NOTE: forecast::checkresiduals() silently applies na.contiguous(), which
# keeps only the longest NA-free stretch (144 of 711 days here). Do the
# checks by hand with na.pass so every residual is used.
diag_resid <- function(fit, name, lag = 28) {
  r   <- residuals(fit)
  fdf <- length(fit$model$phi) + length(fit$model$theta)
  lb  <- Box.test(as.numeric(r), lag = lag, type = "Ljung-Box", fitdf = fdf)
  cat("\n", name, "Ljung-Box (all", sum(!is.na(r)), "residuals): Q* =",
      round(lb$statistic, 2), " df =", lb$parameter, " p =", signif(lb$p.value, 3), "\n")
  png(sprintf("figures/val_%s_residuals.png", name), width = 1500, height = 900, res = 150)
  layout(matrix(c(1, 1, 2, 3), 2, byrow = TRUE))
  plot(train$date, as.numeric(r), type = "l", xlab = NULL, ylab = "Residual (log)",
       main = sprintf("%s residuals  (Ljung-Box lag %d: p = %.2f)", toupper(name), lag, lb$p.value))
  abline(h = 0, lty = 2)
  Acf(r, lag.max = lag, na.action = na.pass, main = "ACF of residuals")
  hist(r, breaks = 60, main = "Histogram", xlab = "Residual")
  dev.off()
}
diag_resid(m1$fit, "m1")
diag_resid(m2$fit, "m2")

# ---------- Validation plot ----------
plot_df <- data.frame(date = valid$date, actual = valid$traffic_volume,
                      fc_m2 = m2$fc, lo = m2$lo, hi = m2$hi, fc_m1 = m1$fc,
                      fc_sn = sn364)
p <- ggplot(plot_df, aes(date)) +
  geom_ribbon(aes(ymin = lo, ymax = hi), fill = "steelblue", alpha = 0.15) +
  geom_line(aes(y = actual, colour = "Actual"), linewidth = 0.35) +
  geom_line(aes(y = fc_sn, colour = "Seasonal naive (lag 364)"), linewidth = 0.3, alpha = 0.7) +
  geom_line(aes(y = fc_m1, colour = "M1 (with trend)"), linewidth = 0.3, alpha = 0.8) +
  geom_line(aes(y = fc_m2, colour = "M2 (no trend)"), linewidth = 0.35) +
  scale_colour_manual(values = c("Actual" = "black", "M2 (no trend)" = "steelblue",
                                 "M1 (with trend)" = "firebrick",
                                 "Seasonal naive (lag 364)" = "darkorange")) +
  labs(title = "Validation: forecasting 2024 from a 2023-12-31 origin",
       subtitle = "Shaded band = M2 95% prediction interval",
       x = NULL, y = "Vehicles per day", colour = NULL) +
  theme_minimal(base_size = 11) + theme(legend.position = "bottom")
ggsave("figures/val_2024_forecast.png", p, width = 10, height = 4.5, dpi = 150)
