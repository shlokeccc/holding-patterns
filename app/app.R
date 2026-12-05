library(shiny)
library(leaflet)
library(dplyr)
library(ggplot2)

# ---- Data (summary results exported from october.Rmd) ----
arrivals <- read.csv("data/arrivals.csv")
arrivals$date <- as.Date(arrivals$date)

loops <- read.csv("data/loops.csv")
loops$date <- as.Date(loops$date)

day_order    <- c("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
loop_types   <- c("Racetrack hold" = "RACETRACK_HOLD", "Vectoring loop" = "VECTORING_LOOP")
loop_colors  <- c("red", "orange")
pal <- colorFactor(loop_colors, domain = unname(loop_types))
min_arrivals <- 100   # hide hours with too few arrivals to give a reliable percentage

# ---- Cost assumptions (same as october.Rmd) ----
burn <- data.frame(
  category  = c("regional jet", "narrowbody", "widebody"),
  burn_low  = c(15, 35, 80),    # kg of fuel per minute
  burn_high = c(25, 45, 120)
)
go_around_min_low  <- 8
go_around_min_high <- 12
co2_per_kg_fuel    <- 3.16
kg_per_gallon      <- 3.04
price_per_gallon   <- 2.50   # placeholder: update with the current jet fuel price

# Formats a low-high pair as "29 to 33", with thousands separators
range_text <- function(low, high) {
  paste(format(round(low), big.mark = ","), "to", format(round(high), big.mark = ","))
}

# ---- Layout ----
ui <- fluidPage(
  titlePanel("Stacked: the hidden cost of waiting to land at Sea-Tac"),
  sidebarLayout(
    sidebarPanel(
      dateRangeInput("dates", "Dates (UTC)",
                     start = min(arrivals$date), end = max(arrivals$date),
                     min = min(arrivals$date), max = max(arrivals$date)),
      checkboxGroupInput("types", "Loops to show on the map",
                         choices = loop_types, selected = loop_types),
      hr(),
      p("Airline arrivals at Seattle-Tacoma (SEA), October 1 to 31, 2026."),
      p("Extra flying = a holding pattern, a vectoring loop, or a go-around.
         The map shows loops; go-arounds happen at the airport itself."),
      p("Checked against a hand-reviewed sample: about 90% of flagged flights really flew extra.
         The detector misses some long circuits, so these figures are likely underestimates."),
      p("Cost figures are estimates given as ranges. Fuel burn depends on aircraft size,
         guessed from the airline. Each go-around is assumed to add 8 to 12 minutes.
         Fuel price used: $", price_per_gallon, " per gallon."),
      p("Data: OpenSky Network. See the README for the full method and limitations.")
    ),
    mainPanel(
      fluidRow(
        column(4, h2(textOutput("n_arrivals")), p("airline arrivals")),
        column(4, h2(textOutput("n_extra")),    p("flew extra before landing")),
        column(4, h2(textOutput("pct_extra")),  p("of arrivals"))
      ),
      h4("What the extra flying cost (estimated)"),
      fluidRow(
        column(3, h3(textOutput("hours")), p("extra hours of flying")),
        column(3, h3(textOutput("fuel")),  p("tonnes of fuel")),
        column(3, h3(textOutput("co2")),   p("tonnes of CO2")),
        column(3, h3(textOutput("money")), p("dollars of fuel"))
      ),
      h4("Where arrivals circled"),
      leafletOutput("map", height = 450),
      h4("When SEA makes arrivals circle"),
      plotOutput("by_hour", height = 280),
      plotOutput("by_day", height = 280)
    )
  )
)

# ---- Logic ----
server <- function(input, output, session) {
  
  # Arrivals and loops inside the chosen dates (and loop types)
  chosen_arrivals <- reactive({
    arrivals |> filter(date >= input$dates[1], date <= input$dates[2])
  })
  
  chosen_loops <- reactive({
    loops |> filter(date >= input$dates[1], date <= input$dates[2],
                    type %in% input$types)
  })
  
  # Headline numbers
  output$n_arrivals <- renderText(format(nrow(chosen_arrivals()), big.mark = ","))
  output$n_extra    <- renderText(sum(chosen_arrivals()$extra))
  output$pct_extra  <- renderText(sprintf("%.2f%%", 100 * mean(chosen_arrivals()$extra)))
  
  # Cost: extra minutes per aircraft category, then fuel, CO2 and dollars (low and high)
  cost <- reactive({
    chosen_arrivals() |>
      group_by(category) |>
      summarise(loop_minutes = sum(loop_minutes),
                go_arounds   = sum(n_go_arounds)) |>
      left_join(burn, by = "category") |>
      mutate(minutes_low  = loop_minutes + go_arounds * go_around_min_low,
             minutes_high = loop_minutes + go_arounds * go_around_min_high,
             fuel_low     = minutes_low * burn_low,
             fuel_high    = minutes_high * burn_high) |>
      summarise(minutes_low  = sum(minutes_low),  minutes_high = sum(minutes_high),
                fuel_low     = sum(fuel_low),     fuel_high    = sum(fuel_high))
  })
  
  output$hours <- renderText(range_text(cost()$minutes_low / 60, cost()$minutes_high / 60))
  output$fuel  <- renderText(range_text(cost()$fuel_low / 1000, cost()$fuel_high / 1000))
  output$co2   <- renderText(range_text(cost()$fuel_low * co2_per_kg_fuel / 1000,
                                        cost()$fuel_high * co2_per_kg_fuel / 1000))
  output$money <- renderText(paste0("$", range_text(cost()$fuel_low / kg_per_gallon * price_per_gallon,
                                                    cost()$fuel_high / kg_per_gallon * price_per_gallon)))
  
  # Map of loop locations
  output$map <- renderLeaflet({
    m <- leaflet() |>
      addTiles() |>
      setView(lng = -122.31, lat = 47.6, zoom = 8) |>
      addLegend(colors = loop_colors, labels = names(loop_types), title = "Loop type")
    
    if (nrow(chosen_loops()) > 0) {
      m <- m |>
        addCircleMarkers(data = chosen_loops(), lng = ~lon, lat = ~lat,
                         color = ~pal(type), radius = 6, stroke = FALSE, fillOpacity = 0.75,
                         label = ~paste0(callsign, " | ", round(minutes), " min | ", date))
    }
    m
  })
  
  # Share of arrivals with extra flying, by hour (Seattle time)
  output$by_hour <- renderPlot({
    by_hour <- chosen_arrivals() |>
      group_by(hour) |>
      summarise(arrivals = n(), extra = sum(extra)) |>
      filter(arrivals >= min_arrivals) |>
      mutate(percent = 100 * extra / arrivals)
    
    validate(need(nrow(by_hour) > 0,
                  "Not enough arrivals in this date range. Try a longer range."))
    
    ggplot(by_hour, aes(hour, percent)) +
      geom_col(fill = "steelblue") +
      geom_text(aes(label = extra), vjust = -0.4, size = 3.5) +
      scale_x_continuous(breaks = seq(0, 23, 3)) +
      labs(x = "Hour of arrival (Seattle time)", y = "% with extra flying",
           subtitle = "Number above each bar = arrivals with extra flying") +
      theme_minimal(base_size = 13)
  })
  
  # Share of arrivals with extra flying, by day of the week
  output$by_day <- renderPlot({
    chosen_arrivals() |>
      group_by(weekday) |>
      summarise(arrivals = n(), extra = sum(extra)) |>
      mutate(percent = 100 * extra / arrivals,
             weekday = factor(weekday, levels = day_order)) |>
      ggplot(aes(weekday, percent)) +
      geom_col(fill = "steelblue") +
      geom_text(aes(label = extra), vjust = -0.4, size = 3.5) +
      labs(x = NULL, y = "% with extra flying",
           subtitle = "By day of the week. One month of data, so a few bad days can dominate.") +
      theme_minimal(base_size = 13)
  })
}

shinyApp(ui, server)