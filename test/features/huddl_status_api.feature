@async @database @conn @huddl_status_api
Feature: Read a huddl's status through the API
  As an API client
  I want a huddl to say whether it is upcoming, happening or over
  So that I do not have to work it out from its dates

  Scenario Outline: A huddl is completed from the moment it ends
    Given a full public huddl and an authenticated API caller
    When I read the huddl status through "<api>"
    Then the API reports the huddl status as "upcoming"
    When the huddl has ended
    And I read the huddl status through "<api>"
    Then the API reports the huddl status as "completed"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A huddl under way is in progress
    Given a full public huddl and an authenticated API caller
    And the huddl started half an hour ago
    When I read the huddl status through "<api>"
    Then the API reports the huddl status as "in_progress"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A cancelled huddl stays cancelled after its end time
    Given a full public huddl and an authenticated API caller
    And the organizer cancels the huddl
    And the huddl has ended
    When I read the huddl status through "<api>"
    Then the API reports the huddl status as "cancelled"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A huddl says it is full before I ask for a spot
    Given a full public huddl and an authenticated API caller
    When I read the huddl status through "<api>"
    Then the API reports that the huddl is full
    When the last confirmed attendee cancels
    And I read the huddl status through "<api>"
    Then the API reports that the huddl has room

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A huddl says how many are going and how many spots are left
    Given a full public huddl and an authenticated API caller
    When I read the huddl status through "<api>"
    Then the API reports 1 going and 0 spots left
    When the organizer raises the attendee limit to 4
    And I read the huddl status through "<api>"
    Then the API reports 1 going and 3 spots left
    When I RSVP to the huddl through "<api>"
    And I read the huddl status through "<api>"
    Then the API reports 2 going and 2 spots left

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: People on the waitlist are not counted as going
    Given a full public huddl and an authenticated API caller
    When I join the huddl waitlist through "<api>"
    And I read the huddl status through "<api>"
    Then the API reports 1 going and 0 spots left

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A huddl without a limit has no number of spots left
    Given a full public huddl and an authenticated API caller
    When the organizer removes the attendee limit
    And I read the huddl status through "<api>"
    Then the API reports 1 going and no limit on spots

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
