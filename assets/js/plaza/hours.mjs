export const HOURS = ["day", "evening", "night"]

export const timeOfDay = (hour = new Date().getHours()) =>
  hour >= 6 && hour < 17 ? "day" : hour >= 17 && hour < 20 ? "evening" : "night"
