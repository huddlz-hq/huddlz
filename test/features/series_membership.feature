@async @database @conn @series_membership
Feature: A recurring series stays with its group
  As a group organizer
  I want only my own group's organizers to change our recurring series
  So that the people going can rely on the dates they RSVPd to

  Scenario Outline: Editing a whole series cannot reach another group's series
    Given a group has a weekly series that people are going to
    And I organize a different group with a huddl of my own
    When I edit my huddl and its whole series through "<api>", naming the other group's series
    Then the other group's series is exactly as it was
    And nobody going to the other group's series is told it changed
    And none of my group's huddlz is part of the other group's series

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A new huddl cannot be scheduled into another group's series
    Given a group has a weekly series that people are going to
    And I organize a different group with a huddl of my own
    When I schedule a huddl through "<api>", naming the other group's series
    Then none of my group's huddlz is part of the other group's series
    And the other group's series is exactly as it was

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  @one_off_update
  Scenario Outline: A whole-series request for a one-off updates its attendees once
    Given a group has a weekly series that people are going to
    And I organize a different group with a huddl of my own
    And an attendee is going to my "<kind>" one-off
    When I rename my huddl through the API requesting the whole series "<schedule>"
    Then its attendee receives exactly one ordinary update for the renamed huddl
    And the other group's series is exactly as it was

    Examples:
      | kind     | schedule           |
      | ordinary | with a schedule    |
      | detached | without a schedule |
