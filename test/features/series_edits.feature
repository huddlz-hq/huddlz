@async @database @conn
Feature: Editing a whole series
  As an organizer
  I want a change to the whole series to change only that
  So that what I did to a single date isn't undone behind people's backs

  Background:
    Given a series runs every Sunday at 6:00 PM until the 29th
    And its second date was moved to Tuesday at 8:30 PM with a limit of 5, and a visitor is going to it
    And its third date was cancelled

  Scenario: Renaming the series
    When the organizer renames the whole series
    Then every date has the new name
    And the second date is still on Tuesday at 8:30 PM with a limit of 5
    And the third date is still cancelled
    And the visitor gets one email, saying the title changed

  Scenario: Changing a detail that people going don't need to hear about
    When the organizer changes the description of the whole series
    Then every date has the new description
    And the second date is still on Tuesday at 8:30 PM with a limit of 5
    And the visitor gets no email

  Scenario: Changing the limit of the series
    When the organizer sets a limit of 20 for the whole series
    Then every date has a limit of 20
    And the second date is still on Tuesday at 8:30 PM
    And the visitor gets no email

  Scenario: Choosing a new cover for the series
    Given its second date has a cover of its own
    And its third date has a cover of its own
    When the organizer picks a new cover for the whole series
    Then they are warned that it replaces the cover of every later date
    When they save it
    Then every date shows the new cover
    And the third date is still cancelled, with its own cover
    And nobody gets an email

  Scenario: A new cover for the series that can't be saved
    Given its second date has a cover of its own
    When the organizer picks a new cover for the whole series
    And saving it fails partway through the later dates
    Then they are told that the cover could not be saved
    And the second date is the only one with a cover
    When they save it again
    Then every date shows the new cover

  Scenario: Choosing a new cover for a single date
    Given its second date has a cover of its own
    When the organizer picks a new cover for the first date only
    Then they are not warned about the later dates
    When they save it
    Then only the first date shows the new cover

  Scenario: Adding dates to the series
    When the organizer extends the series by 2 weeks
    Then the series has 2 new dates, on Sunday at 6:00 PM
    And the second date is still on Tuesday at 8:30 PM with a limit of 5
    And the third date is still cancelled
    And the member gets one email, about 2 more dates
    And the visitor gets no email

  Scenario: Adding dates to a series with a cover
    Given its first date has a cover of its own
    And its second date has a cover of its own
    When the organizer extends the series by 2 weeks
    Then the 2 new dates have the cover of the first date
    And the second date still has its own cover

  Scenario: Adding dates from the date that was moved
    When the organizer extends the series by 2 weeks from its second date
    Then the series has 2 new dates, on Sunday at 6:00 PM
    And the member gets one email, about 2 more dates

  Scenario: Changing the time of the series
    When the organizer moves the whole series to 7:00 PM
    Then every date is at 7:00 PM, on the day it was on
    And the third date is still cancelled
    And the second date still has a limit of 5
    And the visitor gets one email, saying the start time changed

  Scenario: Changing the time from the date that was moved
    When the organizer moves the whole series to 7:00 PM from its second date
    Then every date from the second is at 7:00 PM, on the day it was on
    And the third date is still cancelled

  Scenario: Changing how long the series lasts
    When the organizer makes the whole series last 2 hours
    Then every date lasts 2 hours
    And the second date is still on Tuesday at 8:30 PM with a limit of 5
    And the third date is still cancelled
    And the visitor gets one email, saying the end time changed

  Scenario: Changing how long the series lasts from the date that was moved
    When the organizer makes the whole series last 2 hours from its second date
    Then every date from the second lasts 2 hours
    And the last date is still on Sunday at 6:00 PM

  Scenario: Moving the series to another day
    When the organizer moves the whole series to Mondays, until the 30th
    Then every date that is on is on Monday at 6:00 PM
    And the third date is still cancelled
    And the second date still has a limit of 5
    And the visitor gets one email, saying the start time changed

  Scenario: Repeating less often
    When the organizer makes the series repeat every two weeks
    Then only the first and last dates are on
    And the third date is still cancelled

  Scenario: Choosing the whole series after making a change
    Given the series was changed to repeat every two weeks
    When the organizer types a new name before choosing the whole series
    Then every date has the new name
    And only the first and last dates are on

  Scenario: Going back to one date for a moment after choosing a new schedule
    When the organizer picks every two weeks, types a new name with one date chosen, and goes back to the whole series
    Then every date has the new name
    And only the first and last dates are on
