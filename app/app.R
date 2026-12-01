library(shiny)
library(leaflet)
library(dplyr)
library(ggplot2)

# ---- Data (summary results exported from october.Rmd) ----
arrivals <- read.csv("data/arrivals.csv")
arrivals$date <- as.Date(arrivals$date)

loops <- read.csv("data/loops.csv")
loops$date <- as.Date(loops$date)

day_order  <- c("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
loop_types <- c("Racetrack hold" = "RACETRACK_HOLD", "Vectoring loop" = "VECTORING_LOOP")
pal <- colorFactor(c("red", "orange"), domain = unname(loop_types))

# ---- Layout ----
ui <- fluidPage(
  titlePanel("Stacked: the hidden cost of waiting to land at Sea-Tac"),
  sidebarLayout(
    sidebarPanel(
      dateRangeInput("dates", "Dates",
                     start = min(arrivals$date), end = max(arrivals$date),
                     min = min(arrivals$date), max = max(arrivals$date)),
      checkboxGroupInput("types", "Loops to show on the map",
                         choices = loop_types, selected = loop_types),
      hr(),
      p("Airline arrivals at Seattle-Tacoma (SEA), October 2026."),
      p("Extra flying = a holding pattern, a vectoring loop, or a go-around."),
      p("Data: OpenSky Network. Fuel and cost figures are estimates; see the README for the method and limitations.")
    ),
    mainPanel(
      fluidRow(
        column(4, h2(textOutput("n_arrivals")), p("airline arrivals")),
        column(4, h2(textOutput("n_extra")),    p("flew extra before landing")),
        column(4, h2(textOutput("pct_extra")),  p("of arrivals"))
      ),
      h4("Where arrivals circled"),
      leafletOutput("map", height = 450),
      h4("When SEA makes arrivals circle"),
      plotOutput("by_hour", height = 260),
      plotOutput("by_day", height = 260)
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
  
  # Map of loop locations
  output$map <- renderLeaflet({
    m <- leaflet() |>
      addTiles() |>
      setView(lng = -122.31, lat = 47.6, zoom = 8) |>
      addLegend(pal = pal, values = unname(loop_types), title = "Loop type")
    
    if (nrow(chosen_loops()) > 0) {
      m <- m |>
        addCircleMarkers(data = chosen_loops(), lng = ~lon, lat = ~lat,
                         color = ~pal(type), radius = 6, stroke = FALSE, fillOpacity = 0.75,
                         label = ~paste0(callsign, " | ", round(minutes), " min | ", date))
    }
    m
  })
  
  # Share of arrivals with extra flying, by hour
  output$by_hour <- renderPlot({
    chosen_arrivals() |>
      group_by(hour) |>
      summarise(arrivals = n(), extra = sum(extra)) |>
      filter(arrivals >= 30) |>
      mutate(percent = 100 * extra / arrivals) |>
      ggplot(aes(hour, percent)) +
      geom_col(fill = "steelblue") +
      scale_x_continuous(breaks = seq(0, 23, 3)) +
      labs(x = "Hour of arrival (Seattle time)", y = "% with extra flying")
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
      labs(x = NULL, y = "% with extra flying")
  })
}

shinyApp(ui, server)
